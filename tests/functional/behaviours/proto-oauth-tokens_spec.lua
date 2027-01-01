-- Integration binding for proto-oauth-tokens.feature: the request runs through the real request code, the real
-- environment files, a real buffer and the real OpenSSL process for a JWT. Only the curl boundary is stubbed.
local CMD = require("kulala.cmd")
local DB = require("kulala.db")
local h = require("test_helper")
local replace = require("test_helper.replace").replace

-- The editor's print, from the test helper: the Logger writes through vim.print.
local real_print = h.real_print

local TOKEN_URL = "https://auth.example.com/token"
local API_URL = "https://api.example.com/data"

local function write_file(path, content)
  local file = assert(io.open(path, "w"))
  file:write(content)
  file:close()
end

local function shown()
  return vim.api.nvim_exec2("messages", { output = true }).output
end

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd or {}) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function hex(text)
  return (text:gsub(".", function(c)
    return ("%02x"):format(c:byte())
  end))
end

local function bearer_of(cmd)
  for i, arg in ipairs(cmd or {}) do
    if arg == "-H" then
      local token = cmd[i + 1]:match("^Authorization:%s*Bearer (.+)$")
      if token then return token end
    end
  end
end

describe("OAuth access tokens for requests (integration)", function()
  local dir, sent, replies, real_system

  local function set_config(config, auth_data, variable)
    write_file(
      dir .. "/http-client.env.json",
      vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = config } } } }
    )
    write_file(
      dir .. "/http-client.private.env.json",
      vim.json.encode {
        dev = { Security = { Auth = { ["auth-id"] = { auth_data = auth_data or {} } } } },
      }
    )
    write_file(dir .. "/main.http", "GET " .. API_URL .. "\n")
    variable = variable or '{{$auth.token("auth-id")}}'
    DB.set_current_buffer(
      h.create_buf({ "GET " .. API_URL, "Authorization: Bearer " .. variable }, dir .. "/main.http")
    )
    vim.g.kulala_selected_env = "dev"
  end

  local function sent_to(url)
    return vim.iter(sent):find(function(cmd)
      return cmd[#cmd] == url
    end)
  end

  -- Runs one request with the token variable of "auth-id" and waits until the API request has been sent.
  local function run_request()
    CMD.run_parser(nil, 0, function() end)
    vim.wait(3000, function()
      return sent_to(API_URL) ~= nil
        or shown():find("Auth config", 1, true) ~= nil
        or shown():find("key not found", 1, true) ~= nil
    end, 10)
  end

  before_each(function()
    vim.print = real_print
    CMD.queue:reset()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    sent, replies = {}, {}
    real_system = vim.system
    DB.data, DB.current_buffer = nil, nil
    vim.cmd("messages clear")
    replace(vim, "system", function(cmd, _, on_exit)
      table.insert(sent, cmd)
      local reply = replies[cmd[#cmd]] or {}
      if on_exit then
        on_exit { code = 0, signal = 0, stdout = reply.stdout or '{ "response_code": 200 }', stderr = "" }
      end
      return {
        wait = function()
          return {}
        end,
        kill = function() end,
        is_closing = function()
          return false
        end,
      }
    end)
  end)

  after_each(function()
    CMD.queue:reset()
    vim.system = real_system
    h.delete_all_bufs()
    DB.data, DB.current_buffer = nil, nil
    vim.g.kulala_selected_env = nil
    vim.fn.delete(dir, "rf")
  end)

  local CLIENT =
    { Type = "OAuth2", ["Client ID"] = "client-id", ["Client Secret"] = "client-secret", ["Token URL"] = TOKEN_URL }

  local function with(overrides, removed)
    local config = vim.deepcopy(CLIENT)
    for key, value in pairs(overrides or {}) do
      config[key] = value
    end
    for _, key in ipairs(removed or {}) do
      config[key] = nil
    end
    return config
  end

  local function fresh(value)
    return { access_token = value, acquired_at = os.time(), expires_in = 3600 }
  end

  for _, case in ipairs { { variable = "token", stored = true }, { variable = "token", stored = false } } do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: The token variable sends the stored token or a newly acquired one
    it("sends " .. (case.stored and "the stored token" or "a token that was just acquired") .. " to the API", function()
      if case.stored then
        set_config(with { ["Grant Type"] = "Client Credentials" }, fresh("stored-1"))
      else
        set_config(with { ["Grant Type"] = "Client Credentials" })
        replies[TOKEN_URL] = { stdout = '{"access_token":"acquired-1","expires_in":3600}' }
      end

      run_request()

      assert.equal(case.stored and "stored-1" or "acquired-1", bearer_of(sent_to(API_URL)), shown())
    end)
  end

  for _, case in ipairs { { idvar = true }, { idvar = false } } do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: The ID token is sent when the ID token variable or setting is used
    it(
      "sends the stored ID token when " .. (case.idvar and "the idToken variable is used" or "Use ID Token is true"),
      function()
        local id_data = { id_token = "id-1", access_token = "access-1", acquired_at = os.time(), expires_in = 3600 }
        local variable = case.idvar and '{{$auth.idToken("auth-id")}}' or '{{$auth.token("auth-id")}}'
        set_config(with { ["Grant Type"] = "Client Credentials", ["Use ID Token"] = not case.idvar }, id_data, variable)

        run_request()

        assert.equal("id-1", bearer_of(sent_to(API_URL)), shown())
      end
    )
  end

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: Acquire Automatically false sends a stored token and asks for no new token
  it("sends the stored token and asks for no new token when Acquire Automatically is false", function()
    set_config(with { ["Grant Type"] = "Client Credentials", ["Acquire Automatically"] = false }, fresh("stored-1"))

    run_request()

    assert.equal("stored-1", bearer_of(sent_to(API_URL)), shown())
    assert.is_nil(sent_to(TOKEN_URL))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: A token variable with an unknown configuration name logs an error
  it("logs Auth config key not found. for a configuration name that does not exist", function()
    set_config(with { ["Grant Type"] = "Client Credentials" }, nil, '{{$auth.token("missing-id")}}')

    run_request()

    assert.is_not_nil(shown():find("Auth config key not found.", 1, true), shown())
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: A missing required field is named with its configuration id in the log
  it("names the missing Token URL and the configuration id in the log", function()
    set_config(with({ ["Grant Type"] = "Client Credentials" }, { "Token URL" }))

    run_request()

    local out = shown()
    assert.is_not_nil(out:find("[Token URL]", 1, true), out)
    assert.is_not_nil(out:find("auth-id", 1, true), out)
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The password grant exchanges the username and password for a token
  it("exchanges the username and password for a token that the API receives", function()
    set_config(with { ["Grant Type"] = "Password", Username = "alice", Password = "s3cret" })
    replies[TOKEN_URL] = { stdout = '{"access_token":"password-token","expires_in":3600}' }

    run_request()

    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_not_nil(body:find("username=alice", 1, true), body)
    assert.is_not_nil(body:find("password=s3cret", 1, true), body)
    assert.equal("password-token", bearer_of(sent_to(API_URL)), shown())
  end)

  local PASSWORD_SECRET_CASES = {
    { method = "basic", expect = "basic" },
    { method = "in body", expect = "body" },
    { method = "none", expect = "none" },
  }

  for _, case in ipairs(PASSWORD_SECRET_CASES) do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: The Password grant sends the client secret as configured
    it("Password grant with the method " .. case.method .. " sends the client secret as configured", function()
      set_config(with {
        ["Grant Type"] = "Password",
        ["Client Credentials"] = case.method,
        ["Client Secret"] = "s3cret",
        Username = "alice",
        Password = "hunter2",
      })
      replies[TOKEN_URL] = { stdout = '{"access_token":"token-1","expires_in":3600}' }

      run_request()

      local token_cmd = sent_to(TOKEN_URL)
      local body = arg_after(token_cmd, "-d")
      local basic = "Authorization: Basic " .. vim.base64.encode("client-id:s3cret")

      if case.expect == "basic" then
        assert.is_true(vim.tbl_contains(token_cmd, basic), vim.inspect(token_cmd))
        assert.is_nil(body:find("client_secret=", 1, true))
      elseif case.expect == "body" then
        assert.is_not_nil(body:find("client_secret=s3cret", 1, true), body)
        assert.is_false(vim.tbl_contains(token_cmd, basic))
      else
        assert.is_nil(body:find("client_secret=", 1, true), body)
        assert.is_false(vim.tbl_contains(token_cmd, basic))
      end
    end)
  end

  local SECRET_CASES = {
    { method = "basic", expect = "basic" },
    { method = "in body", expect = "body" },
    { method = "none", expect = "none" },
  }

  for _, case in ipairs(SECRET_CASES) do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: Client Credentials sends the client secret as configured
    it("Client Credentials with the method " .. case.method .. " sends the client secret as configured", function()
      set_config(with {
        ["Grant Type"] = "Client Credentials",
        ["Client Credentials"] = case.method,
        ["Client Secret"] = "s3cret",
      })
      replies[TOKEN_URL] = { stdout = '{"access_token":"token-1","expires_in":3600}' }

      run_request()

      local token_cmd = sent_to(TOKEN_URL)
      local body = arg_after(token_cmd, "-d")
      local basic = "Authorization: Basic " .. vim.base64.encode("client-id:s3cret")

      if case.expect == "basic" then
        assert.is_true(vim.tbl_contains(token_cmd, basic), vim.inspect(token_cmd))
        assert.is_nil(body:find("client_secret=", 1, true))
      elseif case.expect == "body" then
        assert.is_not_nil(body:find("client_secret=s3cret", 1, true), body)
        assert.is_false(vim.tbl_contains(token_cmd, basic))
      else
        assert.is_nil(body:find("client_secret=", 1, true), body)
        assert.is_false(vim.tbl_contains(token_cmd, basic))
      end
    end)
  end

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The jwt method sends a signed JWT unless an Assertion is set
  it("sends a JWT that OpenSSL signs with the Client Secret when no Assertion is set", function()
    set_config(with {
      ["Grant Type"] = "Client Credentials",
      ["Client Credentials"] = "jwt",
      ["Client Secret"] = "s3cret",
      JWT = { header = { alg = "HS256", typ = "JWT" }, payload = { sub = "client-id" } },
    })
    replies[TOKEN_URL] = { stdout = '{"access_token":"token-1","expires_in":3600}' }

    run_request()

    local jwt = arg_after(sent_to(TOKEN_URL), "-d"):match("assertion=(.+)$")
    local signing_input, signature = jwt:match("^(.+)%.([^.]+)$")
    local expected = real_system(
      { "openssl", "dgst", "-sha256", "-mac", "HMAC", "-macopt", "hexkey:" .. hex("s3cret"), "-binary" },
      { stdin = signing_input }
    ):wait()
    assert.equal(0, expected.code)
    assert.equal(vim.base64.encode(expected.stdout):gsub("+", "-"):gsub("/", "_"):gsub("=+$", ""), signature)
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The jwt method sends a signed JWT unless an Assertion is set
  it("sends the Assertion value in place of a new JWT when one is set", function()
    set_config(with {
      ["Grant Type"] = "Client Credentials",
      ["Client Credentials"] = "jwt",
      Assertion = "my-assertion",
      JWT = { header = { alg = "HS256", typ = "JWT" }, payload = { sub = "client-id" } },
    })
    replies[TOKEN_URL] = { stdout = '{"access_token":"token-1","expires_in":3600}' }

    run_request()

    assert.is_not_nil(arg_after(sent_to(TOKEN_URL), "-d"):find("assertion=my-assertion", 1, true))
  end)

  local KEY_CASES = {
    { alg = "RS256", removed = {} },
    { alg = "HS256", removed = { "Client Secret" } },
  }

  for _, case in ipairs(KEY_CASES) do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: A JWT without its signing key logs a key not found message
    it("logs a key not found message for " .. case.alg .. " without its signing key", function()
      set_config(with({
        ["Grant Type"] = "Client Credentials",
        ["Client Credentials"] = "jwt",
        JWT = { header = { alg = case.alg, typ = "JWT" }, payload = { sub = "client-id" } },
      }, case.removed))

      run_request()

      assert.is_not_nil(shown():find("key not found", 1, true), shown())
    end)
  end
end)
