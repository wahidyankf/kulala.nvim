-- Integration binding for proto-oauth-flows.feature: the real auth module, real environment files, a real loopback
-- listener for the redirect, and real openssl for PKCE. The token and device requests go through the curl stub;
-- the browser is the test, and it sends the redirect over a real socket.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Oauth = require("kulala.cmd.oauth")

local h = require("test_helper")
local replace = require("test_helper.replace").replace

local TOKEN_URL = "https://auth.example.com/token"
local DEVICE_URL = "https://auth.example.com/device"
local REVOKE_URL = "https://auth.example.com/revoke"
local DEVICE_REPLY = '{"device_code":"dev-1","user_code":"ABCD-EFGH",'
  .. '"verification_url":"https://auth.example.com/activate","interval":0,"expires_in":900}'

local output -- the Output stub's log: the Logger prints through vim.print or vim.notify, which the stub records

local function write_file(path, content)
  local file = assert(io.open(path, "w"))
  file:write(content)
  file:close()
end

local function read_json(path)
  local file = io.open(path, "r")
  if not file then return {} end
  local content = file:read("*a")
  file:close()
  return vim.json.decode(content)
end

-- True when a bind on the port succeeds, that is when nothing listens on it.
local function port_is_free(port)
  local probe = assert(vim.uv.new_tcp())
  local free = probe:bind("127.0.0.1", port) and probe:listen(1, function() end) and true or false
  probe:close()
  return free
end

local function free_port()
  local probe = assert(vim.uv.new_tcp())
  assert(probe:bind("127.0.0.1", 0))
  local port = probe:getsockname().port
  probe:close()
  -- waits until the close has freed the port, so the module can bind it
  assert(vim.wait(1000, function()
    return port_is_free(port)
  end, 10))
  return port
end

-- A browser request to the listener: the body of its answer.
local function browser_get(port, target)
  local client, chunks, done = assert(vim.uv.new_tcp()), {}, false
  client:connect("127.0.0.1", port, function(err)
    assert(not err, err)
    client:write("GET " .. target .. " HTTP/1.1\r\nHost: localhost\r\n\r\n")
    client:read_start(function(_, chunk)
      if chunk then
        table.insert(chunks, chunk)
      else
        done = true
        client:close()
      end
    end)
  end)
  vim.wait(3000, function()
    return done
  end, 5)
  local response = table.concat(chunks)
  return response:match("\r\n\r\n(.*)$") or response
end

-- True when something accepts connections on the port.
local function shown()
  return vim.api.nvim_exec2("messages", { output = true }).output .. table.concat(output.log, "\n")
end

local function wait_for(text, ms)
  return vim.wait(ms or 5000, function()
    return shown():find(text, 1, true) ~= nil
  end, 10)
end

local function flag_value(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

-- An in-memory clipboard provider, so the "+" register works with no clipboard tool.
local function clipboard_provider()
  local store = { ["+"] = { "" }, ["*"] = { "" } }
  return {
    name = "in-memory (integration)",
    copy = {
      ["+"] = function(lines)
        store["+"] = lines
      end,
      ["*"] = function(lines)
        store["*"] = lines
      end,
    },
    paste = {
      ["+"] = function()
        return { store["+"], "v" }
      end,
      ["*"] = function()
        return { store["*"], "v" }
      end,
    },
    cache_enabled = 0,
  }
end

describe("OAuth grant flow steps, integration", function()
  local curl, system, dir, sent, turns, opened, snapshot, saved_clipboard, real_input, saved_options

  local function auth_config(fields)
    return vim.tbl_extend("force", {
      ["Grant Type"] = "Authorization Code",
      ["Client ID"] = "client-1",
      ["Client Credentials"] = "none",
      ["Auth URL"] = "https://auth.example.com/authorize",
      ["Token URL"] = TOKEN_URL,
      ["Device Auth URL"] = DEVICE_URL,
      ["Revoke URL"] = REVOKE_URL,
      ["Acquire Automatically"] = true,
    }, fields)
  end

  -- Writes the environment with the configuration "auth-id" and a buffer in the same folder, as a user has.
  local function set_config(config, private_auth)
    write_file(
      dir .. "/http-client.env.json",
      vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = config } } } }
    )
    write_file(
      dir .. "/http-client.private.env.json",
      vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = { auth_data = private_auth or {} } } } } }
    )
    write_file(dir .. "/main.http", "GET https://example.com/login\n")
    DB.set_current_buffer(h.create_buf({ "GET https://example.com/login" }, dir .. "/main.http"))
    vim.g.kulala_selected_env = "dev"
  end

  local function saved_auth()
    return vim.tbl_get(
      read_json(dir .. "/http-client.private.env.json"),
      "dev",
      "Security",
      "Auth",
      "auth-id",
      "auth_data"
    ) or {}
  end

  -- Each call to the endpoint takes the next reply; the last reply repeats.
  local function reply(url, ...)
    turns[url] = { ... }
  end

  local function sent_to(url)
    return vim
      .iter(sent)
      :filter(function(cmd)
        return cmd[#cmd] == url
      end)
      :totable()
  end

  -- The browser: the test records the URLs it is asked to open.
  local function browser_opens()
    opened = {}
    stub(vim.ui, "open", function(url)
      table.insert(opened, url)
      return true
    end)
  end

  local function on_call(job)
    local cmd = job.args.cmd
    local url = cmd[#cmd]
    table.insert(sent, cmd)
    local queue = turns[url]
    if queue then curl.url_mappings[url] = { stats = #queue > 1 and table.remove(queue, 1) or queue[1] } end
    curl.request(job)
  end

  -- Presses Ctrl-C in the buffer of the flow, as the user does, and runs the mapping it set.
  local function press_ctrl_c()
    if DB.current_buffer and vim.api.nvim_buf_is_valid(DB.current_buffer) then
      for _, map in ipairs(vim.api.nvim_buf_get_keymap(DB.current_buffer, "n")) do
        if map.lhs:lower() == "<c-c>" and map.callback then pcall(map.callback) end
      end
    end
  end

  -- Ends a flow that still waits for its redirect, as Ctrl-C does.
  local function cancel_flow()
    press_ctrl_c()
    vim.wait(300, function()
      return false
    end, 10)
  end

  before_each(function()
    snapshot = assert:snapshot()
    -- the messages these tests read depend on the debug setting, which other specs may change
    saved_options = CONFIG.options
    CONFIG.set { debug = true }
    DB.current_request = nil
    output = h.Output.stub()
    real_input = vim.fn.input
    DB.data, DB.current_buffer = nil, nil
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    sent, turns = {}, {}
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    system = h.System.stub({ "curl" }, { on_call = on_call })
    saved_clipboard = vim.g.clipboard
    vim.g.clipboard = clipboard_provider()
    vim.cmd("messages clear")
  end)

  after_each(function()
    CONFIG.options = saved_options
    output.reset()
    cancel_flow()
    snapshot:revert()
    vim.fn.input = real_input
    vim.g.clipboard = saved_clipboard
    curl.reset()
    system.reset()
    h.delete_all_bufs()
    DB.data, DB.current_buffer = nil, nil
    vim.g.kulala_selected_env = nil
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: The Authorization Code grant opens the browser and waits for the redirect
  it("opens the browser at the Auth URL and sends nothing until the redirect arrives", function()
    local port = free_port()
    set_config(auth_config { ["Redirect URL"] = "http://localhost:" .. port .. "/cb" })
    reply(TOKEN_URL, '{"access_token":"access-1","expires_in":3600}')
    browser_opens()

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(wait_for("Server listening for code/token on 127.0.0.1:" .. port))
    assert.is_true(vim.wait(3000, function()
      return #opened == 1
    end, 10))
    assert.matches("^https://auth%.example%.com/authorize%?", opened[1])
    assert.equal(0, #sent_to(TOKEN_URL))

    browser_get(port, "/cb?code=abc123")

    assert.is_true(vim.wait(5000, function()
      return saved_auth().access_token == "access-1"
    end, 10))
    assert.equal(1, #sent_to(TOKEN_URL))
    assert.is_truthy(flag_value(sent_to(TOKEN_URL)[1], "-d"):find("code=abc123", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: The device flow shows the user code, copies it, and polls for the token
  it("shows the user code, copies it to the clipboard, and polls the Token URL until the token is returned", function()
    set_config(auth_config { ["Grant Type"] = "Device Authorization" })
    curl.stub { [DEVICE_URL] = { stats = DEVICE_REPLY } }
    reply(TOKEN_URL, '{"error":"authorization_pending"}', '{"access_token":"access-1","expires_in":3600}')
    browser_opens()

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(vim.wait(5000, function()
      return saved_auth().access_token == "access-1"
    end, 10))
    assert.is_truthy(shown():find("ABCD-EFGH", 1, true))
    assert.equal("ABCD-EFGH", vim.fn.getreg("+"))
    assert.is_true(#sent_to(TOKEN_URL) >= 2)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A device flow that is never approved logs a timeout
  it("logs a timeout once the device code is never approved", function()
    set_config(auth_config { ["Grant Type"] = "Device Authorization" })
    curl.stub { [DEVICE_URL] = { stats = DEVICE_REPLY } }
    reply(TOKEN_URL, '{"error":"authorization_pending"}')
    browser_opens()

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(wait_for("Timeout acquiring device token for config: auth-id"))
    assert.is_nil(saved_auth().access_token)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: Ctrl-C ends a device poll that is still waiting for the token server
  it("ends a device poll cancelled while its token request is in flight, with no Lua error", function()
    set_config(auth_config { ["Grant Type"] = "Device Authorization" })
    curl.stub { [DEVICE_URL] = { stats = DEVICE_REPLY } }
    reply(TOKEN_URL, '{"access_token":"access-1","expires_in":3600}')
    browser_opens()
    -- the token request stays in flight until the test presses Ctrl-C; the device code request is answered
    local answer = system.opts.on_call
    system.opts.on_call = function(job)
      if job.args.cmd[#job.args.cmd] == TOKEN_URL then system.async = true end
      answer(job)
    end
    -- a bug report would be generated on a Lua error; the answer is No, so the test only reads the messages
    stub(vim.fn, "confirm", 2)

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(vim.wait(5000, function()
      return #sent_to(TOKEN_URL) == 1
    end, 10))
    press_ctrl_c()

    assert.is_true(wait_for("Cancelling token acquisition for config: auth-id"))
    assert.is_nil(shown():find("attempt to index", 1, true), shown())
    assert.is_nil(shown():find("Timeout acquiring device token", 1, true), shown())
    assert.is_nil(saved_auth().access_token)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A token request after a Ctrl-C starts clean and gets its token
  it("ends the token request that Ctrl-C cancelled, and the next device poll gets the token", function()
    set_config(auth_config { ["Grant Type"] = "Device Authorization" })
    curl.stub { [DEVICE_URL] = { stats = DEVICE_REPLY } }
    -- the first token request is never answered, so the next flow gets a pending answer, then the token
    reply(TOKEN_URL, "{}", '{"error":"authorization_pending"}', '{"access_token":"access-1","expires_in":3600}')
    browser_opens()
    local answer, token_calls = system.opts.on_call, 0
    system.opts.on_call = function(job)
      local is_token = job.args.cmd[#job.args.cmd] == TOKEN_URL
      if is_token then token_calls = token_calls + 1 end
      system.async = is_token and token_calls == 1
      answer(job)
    end
    stub(vim.fn, "confirm", 2)

    Oauth.get_token("access_token", "auth-id")
    assert.is_true(vim.wait(5000, function()
      return #sent_to(TOKEN_URL) == 1
    end, 10))
    press_ctrl_c()
    assert.is_true(wait_for("Cancelling token acquisition for config: auth-id"))
    assert.is_true(vim.iter(system.log):any(function(entry)
      return vim.deep_equal(entry, { "kill", 15 })
    end))

    Oauth.get_token("access_token", "auth-id")
    assert.is_true(
      vim.wait(10000, function()
        return saved_auth().access_token == "access-1"
      end, 10),
      shown()
    )
    assert.equal(3, #sent_to(TOKEN_URL))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Client ID and client secret are URL encoded in the token request body
  it("percent-encodes the client ID and client secret in the device token request body", function()
    set_config(auth_config {
      ["Grant Type"] = "Device Authorization",
      ["Client ID"] = "id&x",
      ["Client Secret"] = "a&b=c",
      ["Client Credentials"] = "in body",
    })
    curl.stub { [DEVICE_URL] = { stats = DEVICE_REPLY } }
    reply(TOKEN_URL, '{"access_token":"access-1","expires_in":3600}')
    browser_opens()

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(vim.wait(5000, function()
      return saved_auth().access_token == "access-1"
    end, 10))
    local body = flag_value(sent_to(TOKEN_URL)[1], "-d")
    assert.is_truthy(body:find("client_id=id%26x", 1, true), body)
    assert.is_truthy(body:find("client_secret=a%26b%3Dc", 1, true), body)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A Response Type setting is added to the authorization request
  it("adds response_type id_token token to the browser's Auth URL", function()
    local port = free_port()
    set_config(
      auth_config { ["Redirect URL"] = "http://localhost:" .. port .. "/cb", ["Response Type"] = "id_token token" }
    )
    browser_opens()

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(vim.wait(3000, function()
      return #opened == 1
    end, 10))
    local decoded = opened[1]:gsub("%+", " "):gsub("%%20", " ")
    assert.is_truthy(decoded:find("response_type=id_token token", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: PKCE sends a code challenge that matches the code verifier in the token request
  it("sends a code challenge that is the S256 hash of the verifier the token request sends", function()
    local port = free_port()
    set_config(auth_config { ["Redirect URL"] = "http://localhost:" .. port .. "/cb", PKCE = true })
    reply(TOKEN_URL, '{"access_token":"access-1","expires_in":3600}')
    browser_opens()

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(vim.wait(3000, function()
      return #opened == 1
    end, 10))
    local challenge = opened[1]:match("code_challenge=([^&]+)")
    assert.is_truthy(opened[1]:find("code_challenge_method=S256", 1, true))
    assert.is_truthy(challenge)

    browser_get(port, "/cb?code=abc123")

    assert.is_true(vim.wait(5000, function()
      return #sent_to(TOKEN_URL) == 1
    end, 10))
    local verifier = flag_value(sent_to(TOKEN_URL)[1], "-d"):match("code_verifier=([^&]+)")
    assert.is_truthy(verifier)
    -- the digest is computed by the real openssl, then encoded as base64url without padding
    local hashed = vim
      .system({
        "sh",
        "-c",
        "printf %s '" .. verifier .. "' | openssl dgst -binary -sha256 | openssl base64 -A | tr '+/' '-_' | tr -d '='",
      })
      :wait().stdout
    assert.equal(vim.trim((assert(hashed))), challenge)
  end)

  local AUDIENCE_ROWS = {
    { use = "Everywhere", in_auth = true, in_token = true },
    { use = "In Auth Request", in_auth = true, in_token = false },
    { use = "In Token Request", in_auth = false, in_token = true },
  }

  for _, row in ipairs(AUDIENCE_ROWS) do
    -- @scenario specs/behaviours/proto-oauth-flows.feature: A custom parameter is sent only in the requests its Use setting names
    it(
      "sends the audience parameter as " .. row.use .. " says, and the X-Tenant header with the token request",
      function()
        local port = free_port()
        set_config(auth_config {
          ["Redirect URL"] = "http://localhost:" .. port .. "/cb",
          ["Custom Request Parameters"] = { audience = { Value = "https://my-audience.example", Use = row.use } },
          ["Custom Headers"] = { ["X-Tenant"] = "acme" },
        })
        reply(TOKEN_URL, '{"access_token":"access-1","expires_in":3600}')
        browser_opens()

        Oauth.get_token("access_token", "auth-id")
        assert.is_true(vim.wait(3000, function()
          return #opened == 1
        end, 10))
        browser_get(port, "/cb?code=abc123")
        assert.is_true(vim.wait(5000, function()
          return #sent_to(TOKEN_URL) == 1
        end, 10))

        local param = "&audience=https%3A%2F%2Fmy-audience.example"
        assert.equal(row.in_auth, opened[1]:find(param, 1, true) ~= nil)
        assert.equal(row.in_token, flag_value(sent_to(TOKEN_URL)[1], "-d"):find(param, 1, true) ~= nil)
        assert.is_true(vim.tbl_contains(sent_to(TOKEN_URL)[1], "X-Tenant: acme"))
      end
    )
  end

  -- @scenario specs/behaviours/proto-oauth-flows.feature: Revoke calls the Revoke URL and removes the stored token data
  it("calls the Revoke URL with the access token and removes the stored token data", function()
    set_config(auth_config {}, { access_token = "access-1", refresh_token = "refresh-1", acquired_at = 1700000000 })
    curl.stub { [REVOKE_URL] = { stats = '{"response_code":200}' } }

    Oauth.revoke_token("auth-id")

    assert.is_true(vim.wait(5000, function()
      return #sent_to(REVOKE_URL) == 1
    end, 10))
    assert.is_truthy(flag_value(sent_to(REVOKE_URL)[1], "-d"):find("token=access-1", 1, true))
    assert.is_true(vim.wait(5000, function()
      return saved_auth().access_token == nil and saved_auth().refresh_token == nil
    end, 10))
  end)

  local GRANTS = {
    {
      grant = "Authorization Code",
      fields = { ["Redirect URL"] = "https://app.example.com/callback" },
      answer = "code-1",
    },
    { grant = "Client Credentials", fields = { ["Client Secret"] = "secret-1" } },
    { grant = "Device Authorization", fields = {}, device = true },
    { grant = "Implicit", fields = { ["Redirect URL"] = "https://app.example.com/callback" }, answer = "token-1" },
    { grant = "Password", fields = { Username = "alice", Password = "pw-1", ["Client Secret"] = "s" } },
  }

  for _, case in ipairs(GRANTS) do
    -- @scenario specs/behaviours/proto-oauth-flows.feature: A token without expires_in gets a lifetime of 10 seconds for every grant type
    it("gives the " .. case.grant .. " token a lifetime of 10 seconds when expires_in is missing", function()
      set_config(auth_config(vim.tbl_extend("force", { ["Grant Type"] = case.grant }, case.fields)))
      reply(TOKEN_URL, '{"access_token":"access-1"}')
      if case.device then
        curl.stub {
          [DEVICE_URL] = {
            stats = '{"device_code":"dev-1","user_code":"ABCD-EFGH",'
              .. '"verification_url":"https://auth.example.com/activate","interval":0}',
          },
        }
      end
      if case.answer then replace(vim.fn, "input", function()
        return case.answer
      end) end
      browser_opens()

      Oauth.get_token("access_token", "auth-id")

      -- expires_in is written only with the saved token; acquired_at is also set by the device code step
      assert.is_true(vim.wait(5000, function()
        return saved_auth().expires_in ~= nil
      end, 10))
      assert.equal(10, saved_auth().expires_in)
      assert.is_true(math.abs(saved_auth().acquired_at - os.time()) < 60)
    end)
  end
end)
