-- Unit binding for proto-oauth-tokens.feature.
-- Hermetic: the request runs through the doubles (tests/unit/behaviours/doubles.lua), so the curl command, the environment
-- files and the clock are in memory. The OpenSSL calls behind a JWT are doubled here: the double records the command, so
-- the test can read the key that was used, and writes a fixed signature. The browser redirect of the implicit grant
-- arrives on a fake listener socket that the test drives.
local CONFIG = require("kulala.config")
local Cmd = require("kulala.cmd")
local Crypto = require("kulala.cmd.crypto")
local D = require("unit.behaviours.doubles")

local ENV_PATH = "/ws/http/http-client.env.json"
local PRIVATE_PATH = "/ws/http/http-client.private.env.json"
local TOKEN_URL = "https://auth.example.com/token"
local API_URL = "https://api.example.com/data"
local NOW = 1700000000

local function auth_config(overrides, removed)
  local config = {
    Type = "OAuth2",
    ["Grant Type"] = "Client Credentials",
    ["Client Credentials"] = "basic",
    ["Client ID"] = "client-id",
    ["Client Secret"] = "client-secret",
    ["Token URL"] = TOKEN_URL,
  }
  for key, value in pairs(overrides or {}) do
    config[key] = value
  end
  for _, key in ipairs(removed or {}) do
    config[key] = nil
  end
  return config
end

-- Writes the configuration "auth-id" and the private file with the given saved token data (empty by default).
local function set_config(config, auth_data)
  D.files[ENV_PATH] = vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = config } } } }
  D.files[PRIVATE_PATH] = vim.json.encode {
    dev = { Security = { Auth = { ["auth-id"] = { auth_data = auth_data or {} } } } },
  }
  vim.g.kulala_selected_env = "dev"
end

-- Compares two values and, when they differ, shows what the doubles recorded.
local function expect_eq(expected, actual)
  assert.is_true(
    expected == actual,
    ("expected %s, got %s\nsent: %s\nmessages: %s"):format(
      tostring(expected),
      tostring(actual),
      vim.inspect(D.sent),
      vim.inspect(D.messages)
    )
  )
end

local function fresh_token(value)
  return { access_token = value, acquired_at = NOW, expires_in = 3600 }
end

-- Sends a request with the given header value and returns the run's result.
local function send_with(header)
  return D.run { "GET " .. API_URL, "Authorization: Bearer " .. header }
end

local function sent_to(url)
  return vim.iter(D.sent):find(function(cmd)
    return cmd[#cmd] == url
  end)
end

local function sent_api()
  return sent_to(API_URL)
end

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd or {}) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function headers_of(cmd)
  local out = {}
  for i, arg in ipairs(cmd or {}) do
    if arg == "-H" then table.insert(out, cmd[i + 1]) end
  end
  return out
end

local function bearer_of(cmd)
  for _, header in ipairs(headers_of(cmd)) do
    local token = header:match("^Authorization:%s*Bearer (.+)$")
    if token then return token end
  end
end

local function messages_with(fragment)
  return vim
    .iter(D.messages)
    ---@param message string
    :filter(function(message)
      return message:find(fragment, 1, true) ~= nil
    end)
    :totable()
end

-- The OpenSSL calls of a JWT: each command is recorded, and the signature file gets fixed bytes.
local function openssl_double()
  local commands, counter = {}, 0
  stub(Crypto.boundary, "tmpname", function()
    counter = counter + 1
    return "/ws/tmp/crypto-" .. counter
  end)
  stub(Crypto.boundary, "remove", function() end)
  stub(Crypto.boundary, "execute", function(cmd)
    table.insert(commands, cmd)
    local output = cmd:match("%-out (%S+)")
    D.files[output] = "signature"
    return true
  end)
  return commands
end

local function hex(text)
  return (text:gsub(".", function(c)
    return ("%02x"):format(c:byte())
  end))
end

-- Decodes the first segment of a compact JWT.
local function jwt_header(token)
  local segment = token:match("^([^.]+)%.")
  local standard = segment:gsub("-", "+"):gsub("_", "/")
  standard = standard .. string.rep("=", (4 - #standard % 4) % 4)
  return vim.json.decode(vim.base64.decode(standard))
end

-- A listener that the test drives: the socket the module binds, and the client socket it accepts.
local function fake_listener()
  local sockets = {}

  local function socket()
    local s = { written = {} }
    function s.bind(self, host, port)
      self.host, self.port = host, port
      return true
    end
    function s.listen(self, _, on_connection)
      self.on_connection = on_connection
      return true
    end
    function s.getsockname(self)
      return { ip = self.host, port = self.port }
    end
    function s.accept(self, client)
      self.accepted = client
      return true
    end
    function s.read_start(self, on_read)
      self.on_read = on_read
    end
    function s.write(self, data)
      table.insert(self.written, data)
      return true
    end
    function s.shutdown() end
    function s.close() end
    table.insert(sockets, s)
    return s
  end

  stub(vim.uv, "new_tcp", socket)

  return {
    -- A browser request arrives on the listener: the path and query, as the browser sends them.
    deliver = function(request_line)
      ---@param s kulala.test.Socket
      local server = vim.iter(sockets):find(function(s)
        return s.on_connection ~= nil
      end)
      server.on_connection(nil)
      server.accepted.on_read(nil, request_line .. " HTTP/1.1\r\nHost: localhost\r\n\r\n")
    end,
    -- Delivers once the module has started listening: the flow yields while it reads its config, so the listener may
    -- not exist yet when the browser is opened.
    deliver_when_listening = function(request_line)
      local tries = 0
      local function attempt()
        tries = tries + 1
        ---@param s kulala.test.Socket
        if vim.iter(sockets):any(function(s)
          return s.on_connection ~= nil
        end) then
          return vim.schedule(function()
            vim
              .iter(sockets)
              ---@param s kulala.test.Socket
              :find(function(s)
                return s.on_connection ~= nil
              end)
              .on_connection(nil)
            ---@param s kulala.test.Socket
            local client = vim.iter(sockets):find(function(s)
              return s.accepted ~= nil
            end).accepted
            client.on_read(nil, request_line .. " HTTP/1.1\r\nHost: localhost\r\n\r\n")
          end)
        end
        if tries < 500 then vim.defer_fn(attempt, 10) end
      end
      attempt()
    end,
  }
end

describe("OAuth access tokens for requests (unit)", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    CONFIG.get().initialized = true
    -- The double returns a bare table where Neovim returns a process handle; this one has the methods that code calls.
    local curl = vim.system
    Cmd.queue:reset()
    rawset(vim, "system", function(cmd, opts, on_exit)
      curl(cmd, opts, on_exit)
      return {
        is_closing = function()
          return false
        end,
        kill = function() end,
        wait = function()
          return {}
        end,
        pid = 0,
      }
    end)
    package.loaded["kulala.cmd.oauth"] = nil
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
    Cmd.queue:reset()
    package.loaded["kulala.cmd.oauth"] = nil
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The token variable sends the stored token or a newly acquired one
  it("sends the stored access token when one is saved and not expired", function()
    set_config(auth_config(), fresh_token("stored-1"))

    send_with('{{$auth.token("auth-id")}}')

    expect_eq("stored-1", bearer_of(sent_api()))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The token variable sends the stored token or a newly acquired one
  it("sends a token that was just acquired when no token is saved", function()
    set_config(auth_config())
    D.replies[TOKEN_URL] = { stats = '{"access_token":"acquired-1","expires_in":3600}' }

    send_with('{{$auth.token("auth-id")}}')

    expect_eq("acquired-1", bearer_of(sent_api()))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The ID token is sent when the ID token variable or setting is used
  it("sends the stored ID token when the idToken variable is used", function()
    set_config(auth_config(), {
      id_token = "id-1",
      access_token = "access-1",
      acquired_at = NOW,
      expires_in = 3600,
    })

    send_with('{{$auth.idToken("auth-id")}}')

    expect_eq("id-1", bearer_of(sent_api()))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The ID token is sent when the ID token variable or setting is used
  it("sends the stored ID token when the token variable is used with Use ID Token true", function()
    set_config(auth_config { ["Use ID Token"] = true }, {
      id_token = "id-1",
      access_token = "access-1",
      acquired_at = NOW,
      expires_in = 3600,
    })

    send_with('{{$auth.token("auth-id")}}')

    expect_eq("id-1", bearer_of(sent_api()))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: An expired access token is refreshed before the request is sent
  it("refreshes an expired access token before the request is sent", function()
    set_config(auth_config({ ["Grant Type"] = "Authorization Code" }, { "Client Credentials" }), {
      access_token = "expired-1",
      acquired_at = NOW - 3600,
      expires_in = 3300,
      refresh_token = "refresh-1",
      refresh_token_acquired_at = NOW,
      refresh_token_expires_in = 3600,
    })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"refreshed-1","expires_in":3600}' }

    send_with('{{$auth.token("auth-id")}}')

    local refresh = sent_to(TOKEN_URL)
    assert.is_not_nil(refresh, vim.inspect(D.sent))
    assert.is_true(arg_after(refresh, "-d"):find("grant_type=refresh_token", 1, true) ~= nil)
    expect_eq("refreshed-1", bearer_of(sent_api()))
    local urls = vim.tbl_map(function(cmd)
      return cmd[#cmd]
    end, D.sent)
    local token_at = vim.iter(ipairs(urls)):find(function(_, url)
      return url == TOKEN_URL
    end)
    local api_at = vim.iter(ipairs(urls)):find(function(_, url)
      return url == API_URL
    end)
    assert.is_true(token_at < api_at, vim.inspect(urls))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: Acquire Automatically false sends a stored token and asks for no new token
  it("sends the stored token and requests no new token when Acquire Automatically is false", function()
    set_config(auth_config { ["Acquire Automatically"] = false }, fresh_token("stored-1"))

    send_with('{{$auth.token("auth-id")}}')

    expect_eq("stored-1", bearer_of(sent_api()))
    assert.is_nil(sent_to(TOKEN_URL), vim.inspect(D.sent))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: A token variable with an unknown configuration name logs an error
  it("logs Auth config key not found. for a configuration name that does not exist", function()
    set_config(auth_config())

    D.run { "GET " .. API_URL, 'Authorization: Bearer {{$auth.token("missing-id")}}' }

    assert.is_true(#messages_with("Auth config key not found.") > 0, vim.inspect(D.messages))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: A missing required field is named with its configuration id in the log
  it("names the missing Token URL and the configuration id in the log", function()
    local config = auth_config()
    config["Token URL"] = nil
    set_config(config)

    send_with('{{$auth.token("auth-id")}}')

    assert.is_true(#messages_with("[Token URL]") > 0, vim.inspect(D.messages))
    assert.is_true(#messages_with("auth-id") > 0, vim.inspect(D.messages))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The password grant exchanges the username and password for a token
  it("sends the username and password to the Token URL and uses the token it returns", function()
    set_config(auth_config {
      ["Grant Type"] = "Password",
      Username = "alice",
      Password = "s3cret",
    })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"password-token","expires_in":3600}' }

    send_with('{{$auth.token("auth-id")}}')

    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_true(body:find("username=alice", 1, true) ~= nil, body)
    assert.is_true(body:find("password=s3cret", 1, true) ~= nil, body)
    expect_eq("password-token", bearer_of(sent_api()))
  end)

  local PASSWORD_SECRET_CASES = {
    { method = "basic", check = "basic" },
    { method = "in body", check = "body" },
    { method = "none", check = "none" },
  }

  for _, case in ipairs(PASSWORD_SECRET_CASES) do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: The Password grant sends the client secret as configured
    it("Password grant with the method " .. case.method .. " sends the client secret as configured", function()
      set_config(auth_config {
        ["Grant Type"] = "Password",
        ["Client Credentials"] = case.method,
        ["Client Secret"] = "s3cret",
        Username = "alice",
        Password = "hunter2",
      })
      D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }

      send_with('{{$auth.token("auth-id")}}')

      local token_cmd = sent_to(TOKEN_URL)
      local body = arg_after(token_cmd, "-d")
      local basic = "Authorization: Basic " .. vim.base64.encode("client-id:s3cret")
      local has_basic = vim.tbl_contains(headers_of(token_cmd), basic)

      if case.check == "basic" then
        assert.is_true(has_basic, vim.inspect(headers_of(token_cmd)))
        assert.is_false(body:find("client_secret=", 1, true) ~= nil, body)
      elseif case.check == "body" then
        assert.is_true(body:find("client_secret=s3cret", 1, true) ~= nil, body)
        assert.is_false(has_basic)
      else
        assert.is_false(body:find("client_secret=", 1, true) ~= nil, body)
        assert.is_false(has_basic)
      end
    end)
  end

  local SECRET_CASES = {
    { method = "basic", check = "basic" },
    { method = "in body", check = "body" },
    { method = "none", check = "none" },
  }

  for _, case in ipairs(SECRET_CASES) do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: Client Credentials sends the client secret as configured
    it("Client Credentials with the method " .. case.method .. " sends the client secret as configured", function()
      set_config(auth_config {
        ["Client Credentials"] = case.method,
        ["Client Secret"] = "s3cret",
      })
      D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }

      send_with('{{$auth.token("auth-id")}}')

      local token_cmd = sent_to(TOKEN_URL)
      local body = arg_after(token_cmd, "-d")
      local basic = vim.base64.encode("client-id:s3cret")
      local has_basic = vim.tbl_contains(headers_of(token_cmd), "Authorization: Basic " .. basic)

      if case.check == "basic" then
        assert.is_true(has_basic, vim.inspect(headers_of(token_cmd)))
        assert.is_false(body:find("client_secret=", 1, true) ~= nil, body)
      elseif case.check == "body" then
        assert.is_true(body:find("client_secret=s3cret", 1, true) ~= nil, body)
        assert.is_false(has_basic)
      else
        assert.is_false(body:find("client_secret=", 1, true) ~= nil, body)
        assert.is_false(has_basic)
      end
    end)
  end

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The jwt method sends a signed JWT unless an Assertion is set
  it("sends a JWT signed with the Client Secret when no Assertion is set", function()
    local commands = openssl_double()
    set_config(auth_config {
      ["Client Credentials"] = "jwt",
      ["Client Secret"] = "s3cret",
      JWT = { header = { alg = "HS256", typ = "JWT" }, payload = { sub = "client-id" } },
    })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }

    send_with('{{$auth.token("auth-id")}}')

    assert.is_true(
      ---@param cmd string
      vim.iter(commands):any(function(cmd)
        return cmd:find("-macopt hexkey:" .. hex("s3cret"), 1, true) ~= nil
      end),
      vim.inspect(commands)
    )
    local assertion = arg_after(sent_to(TOKEN_URL), "-d"):match("assertion=(.+)$")
    assert.equal("HS256", jwt_header(assertion).alg)
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The jwt method sends a signed JWT unless an Assertion is set
  it("sends the Assertion value in place of a new JWT when one is set", function()
    local commands = openssl_double()
    set_config(auth_config {
      ["Client Credentials"] = "jwt",
      Assertion = "my-assertion",
      JWT = { header = { alg = "HS256", typ = "JWT" }, payload = { sub = "client-id" } },
    })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }

    send_with('{{$auth.token("auth-id")}}')

    assert.equal(0, #commands, vim.inspect(commands))
    assert.is_true(arg_after(sent_to(TOKEN_URL), "-d"):find("assertion=my-assertion", 1, true) ~= nil)
  end)

  local KEY_CASES = {
    { alg = "RS256", key = "private_key", removed = {} },
    { alg = "HS256", key = "Client Secret", removed = { "Client Secret" } },
  }

  for _, case in ipairs(KEY_CASES) do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: A JWT without its signing key logs a key not found message
    it("logs a key not found message for " .. case.alg .. " when " .. case.key .. " is not set", function()
      set_config(auth_config({
        ["Client Credentials"] = "jwt",
        JWT = { header = { alg = case.alg, typ = "JWT" }, payload = { sub = "client-id" } },
      }, case.removed))

      send_with('{{$auth.token("auth-id")}}')

      assert.is_true(#messages_with("key not found") > 0, vim.inspect(D.messages))
    end)
  end

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The implicit grant returns the access token from the redirect
  it("returns the access token that the browser redirect carries", function()
    local listener = fake_listener()
    stub(vim.ui, "open", function()
      -- The browser opens the authorization page and is redirected to the listener once the listener is up.
      listener.deliver_when_listening("GET /callback?access_token=implicit-1&token_type=bearer")
      return true
    end)
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Implicit",
      ["Client ID"] = "client-id",
      ["Redirect URL"] = "http://localhost:8080/callback",
      ["Auth URL"] = "https://auth.example.com/authorize",
    }

    send_with('{{$auth.token("auth-id")}}')

    assert.equal("implicit-1", bearer_of(sent_api()), vim.inspect(D.messages))
  end)
end)
