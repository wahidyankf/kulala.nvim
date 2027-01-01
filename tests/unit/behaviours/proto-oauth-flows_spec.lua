-- Unit binding for proto-oauth-flows.feature.
-- Hermetic: the grant flows run through the real auth module, with its coroutine and queue. Requests, the browser, the
-- redirect listener, prompts, the clipboard, the PKCE openssl calls and the private env file are doubles. The 30 second
-- redirect timer is held, not run, so a test fires it on demand. "A request using the token variable" enters through
-- Oauth.get_token, the function that {{$auth.token("auth-id")}} calls.
local Async = require("kulala.utils.async")
local CONFIG = require("kulala.config")
local Crypto = require("kulala.cmd.crypto")
local DB = require("kulala.db")
local Oauth = require("kulala.cmd.oauth")
local Tcp = require("kulala.cmd.tcp")

local D = require("unit.behaviours.doubles")
local Waits = require("unit.waits")

local ENV_FILE = "/ws/http/http-client.env.json"
local PRIVATE_FILE = "/ws/http/http-client.private.env.json"
local TOKEN_URL = "https://auth.example.com/token"
local REDIRECT_TIMEOUT = 30000
local RANDOM_BYTES = string.rep("k", 32)

local snapshot, scratch_buf, saved_clipboard
local held_timers, redirect, opened

-- An in-memory clipboard provider, so the "+" register works with no clipboard tool.
local clipboard = { ["+"] = { "" }, ["*"] = { "" } }
local function clipboard_provider()
  return {
    name = "in-memory (unit)",
    copy = {
      ["+"] = function(lines)
        clipboard["+"] = lines
      end,
      ["*"] = function(lines)
        clipboard["*"] = lines
      end,
    },
    paste = {
      ["+"] = function()
        return { clipboard["+"], "v" }
      end,
      ["*"] = function()
        return { clipboard["*"], "v" }
      end,
    },
    cache_enabled = 0,
  }
end

local function flag_value(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

-- The auth configuration "auth-id" of the environment dev, with the fields a grant needs.
local function auth(fields)
  return vim.tbl_extend("force", {
    ["Grant Type"] = "Authorization Code",
    ["Client ID"] = "client-1",
    ["Client Credentials"] = "none",
    ["Auth URL"] = "https://auth.example.com/authorize",
    ["Token URL"] = TOKEN_URL,
    ["Redirect URL"] = "http://localhost:1234/callback",
    ["Device Auth URL"] = "https://auth.example.com/device",
    ["Revoke URL"] = "https://auth.example.com/revoke",
    ["Acquire Automatically"] = true,
  }, fields)
end

local function write_auth(config, private_auth_data)
  D.files[ENV_FILE] = vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = config } } } }
  D.files[PRIVATE_FILE] = vim.json.encode {
    dev = { Security = { Auth = { ["auth-id"] = { auth_data = private_auth_data or {} } } } },
  }
  vim.g.kulala_selected_env = "dev"
end

-- The auth data that the module saved in the private env file for "auth-id".
local function saved_auth()
  local env = vim.json.decode(D.files[PRIVATE_FILE] or "{}")
  return vim.tbl_get(env, "dev", "Security", "Auth", "auth-id", "auth_data") or {}
end

local function wait_until(predicate)
  return vim.wait(3000, predicate, 5)
end

local function sent_to(url)
  return vim
    .iter(D.sent)
    :filter(function(cmd)
      return cmd[#cmd] == url
    end)
    :totable()
end

-- Each call to the endpoint takes the next reply; the last reply repeats.
local function reply_in_turn(url, replies)
  local run = vim.system
  stub(vim, "system", function(cmd, opts, on_exit)
    if cmd[#cmd] == url then
      local stats = #replies > 1 and table.remove(replies, 1) or replies[1]
      D.replies[url] = { stats = stats }
    end
    return run(cmd, opts, on_exit)
  end)
end

-- The browser: each opening is recorded; the result is what vim.ui.open returns.
local function browser(result, err)
  opened = {}
  stub(vim.ui, "open", function(url)
    table.insert(opened, url)
    table.insert(D.events, "browser: " .. url)
    return result, err
  end)
end

-- The redirect listener: the test keeps the handler it is given and sees whether the server stopped.
local function redirect_listener()
  redirect = { stopped = false }
  stub(Tcp, "server", function(_, port, on_request)
    redirect.port, redirect.on_request = port, on_request
    return {
      stop = function()
        redirect.stopped = true
      end,
    }
  end)
end

-- Timers: the 30 second redirect timer is held and fired by the test; the device poll sleep is a double (see before_each).
local function hold_redirect_timer()
  local new_timer = vim.uv.new_timer
  stub(vim.uv, "new_timer", function()
    local real = assert(new_timer())
    local timer = {}
    function timer.start(_, ms, repeat_ms, cb)
      if ms == REDIRECT_TIMEOUT then
        table.insert(held_timers, { ms = ms, fire = cb })
        return
      end
      return real:start(ms, repeat_ms, cb)
    end
    function timer.stop()
      return real:stop()
    end
    function timer.close()
      return real:close()
    end
    return timer
  end)
end

-- openssl: rand writes the verifier bytes; dgst writes a digest that depends only on its input, which is checked.
local function openssl()
  local n = 0
  stub(Crypto.boundary, "tmpname", function()
    n = n + 1
    return "/unit/tmp/pkce-" .. n
  end)
  stub(Crypto.boundary, "remove", function() end)
  stub(Crypto.boundary, "execute", function(cmd)
    if cmd:find(" rand ", 1, true) then
      D.files[cmd:match("%-out (%S+)")] = RANDOM_BYTES
    else
      local out, input = cmd:match("%-out (%S+) (%S+)$")
      D.files[out] = "\1\2\3" .. (D.files[input] or ""):sub(1, 16)
    end
    return 0
  end)
end

-- Asks for the token the way {{$auth.token("auth-id")}} does.
local function get_token()
  Oauth.get_token("access_token", "auth-id")
end

describe("OAuth grant flow steps (unit)", function()
  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    -- a request left from an earlier test would make the parameters of the next request wait for a scheduled step
    DB.current_request = nil
    saved_clipboard = vim.g.clipboard
    vim.g.clipboard = clipboard_provider()
    held_timers = {}
    -- the device poll sleeps between tries; a double of the sleep lets each try run without waiting
    stub(Async, "co_sleep", function() end)
    CONFIG.get().initialized = true
    scratch_buf = vim.api.nvim_create_buf(false, true)
    D.bufs[#D.bufs + 1] = scratch_buf
    DB.set_current_buffer(scratch_buf)
    hold_redirect_timer()
    openssl()
  end)

  after_each(function()
    -- ends a flow still waiting for its redirect, as the timeout would
    for _, timer in ipairs(held_timers) do
      pcall(timer.fire)
    end
    Waits.drain()
    vim.g.clipboard = saved_clipboard
    snapshot:revert()
    D.reset()
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: The Authorization Code grant opens the browser and waits for the redirect
  it("opens the browser at the Auth URL and sends nothing until the redirect arrives", function()
    write_auth(auth { ["Grant Type"] = "Authorization Code" })
    redirect_listener()
    browser(true)
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1","expires_in":3600}' }

    get_token()

    assert.is_true(wait_until(function()
      return #opened == 1
    end))
    assert.matches("^https://auth%.example%.com/authorize%?", opened[1])
    assert.same({}, D.sent)

    redirect.on_request("code=abc123")

    assert.is_true(wait_until(function()
      return saved_auth().access_token == "access-1"
    end))
    assert.equal(1, #sent_to(TOKEN_URL))
    assert.is_truthy(flag_value(sent_to(TOKEN_URL)[1], "-d"):find("code=abc123", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: The device flow shows the user code, copies it, and polls for the token
  it("shows the user code, copies it to the clipboard, and polls the Token URL until the token is returned", function()
    write_auth(auth { ["Grant Type"] = "Device Authorization" })
    D.replies["https://auth.example.com/device"] = {
      stats = '{"device_code":"dev-1","user_code":"ABCD-EFGH",'
        .. '"verification_url":"https://auth.example.com/activate","interval":0,"expires_in":900}',
    }
    reply_in_turn(TOKEN_URL, {
      '{"error":"authorization_pending"}',
      '{"access_token":"access-1","expires_in":3600}',
    })
    browser(true)

    get_token()

    assert.is_true(wait_until(function()
      return saved_auth().access_token == "access-1"
    end))
    ---@param message string
    assert.is_true(vim.iter(D.messages):any(function(message)
      return message:find("ABCD-EFGH", 1, true) ~= nil
    end))
    assert.equal("ABCD-EFGH", vim.fn.getreg("+"))
    assert.is_true(#sent_to(TOKEN_URL) >= 2)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: Ctrl-C ends a device poll that is still waiting for the token server
  it("ends a device poll cancelled while its token request is in flight, with no Lua error", function()
    write_auth(auth { ["Grant Type"] = "Device Authorization" })
    D.replies["https://auth.example.com/device"] = {
      stats = '{"device_code":"dev-1","user_code":"ABCD-EFGH",'
        .. '"verification_url":"https://auth.example.com/activate","interval":0,"expires_in":900}',
    }
    local run_curl, held = vim.system, nil
    stub(vim, "system", function(cmd, opts, on_exit)
      if cmd[#cmd] ~= TOKEN_URL then return run_curl(cmd, opts, on_exit) end
      -- the token request stays in flight until the test presses Ctrl-C
      held = on_exit
      return {
        wait = function()
          return {}
        end,
        kill = function() end,
      }
    end)
    browser(true)
    stub(vim.fn, "confirm", 2) -- a Lua error would offer a bug report; No keeps the test to the messages

    get_token()

    assert.is_true(wait_until(function()
      return held ~= nil
    end))
    ---@param map vim.api.keyset.get_keymap
    local ctrl_c = vim.iter(vim.api.nvim_buf_get_keymap(scratch_buf, "n")):find(function(map)
      return map.lhs:lower() == "<c-c>"
    end)
    assert.is_not_nil(ctrl_c)
    ctrl_c.callback()

    ---@param message string
    assert.is_true(vim.iter(D.messages):any(function(message)
      return message:find("Cancelling token acquisition for config: auth-id", 1, true) ~= nil
    end))
    ---@param message string
    assert.is_false(vim.iter(D.messages):any(function(message)
      return message:find("attempt to index", 1, true) ~= nil
    end))
    ---@param message string
    assert.is_false(vim.iter(D.messages):any(function(message)
      return message:find("Timeout acquiring device token", 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A token request after a Ctrl-C starts clean and gets its token
  it("ends the token request that Ctrl-C cancelled, and the next device poll gets the token", function()
    write_auth(auth { ["Grant Type"] = "Device Authorization" })
    D.replies["https://auth.example.com/device"] = {
      stats = '{"device_code":"dev-1","user_code":"ABCD-EFGH",'
        .. '"verification_url":"https://auth.example.com/activate","interval":0,"expires_in":900}',
    }
    local run_curl, token_calls, killed, held = vim.system, 0, 0, nil
    stub(vim, "system", function(cmd, opts, on_exit)
      if cmd[#cmd] ~= TOKEN_URL then return run_curl(cmd, opts, on_exit) end
      token_calls = token_calls + 1
      if token_calls == 1 then
        -- the first token request stays in flight until Ctrl-C
        held = on_exit
        return {
          wait = function()
            return {}
          end,
          kill = function()
            killed = killed + 1
          end,
        }
      end
      local stats = token_calls == 2 and '{"error":"authorization_pending"}'
        or '{"access_token":"access-1","expires_in":3600}'
      D.replies[TOKEN_URL] = { stats = stats }
      return run_curl(cmd, opts, on_exit)
    end)
    browser(true)
    stub(vim.fn, "confirm", 2)

    get_token()
    assert.is_true(wait_until(function()
      return held ~= nil
    end))
    ---@param map vim.api.keyset.get_keymap
    local ctrl_c = vim.iter(vim.api.nvim_buf_get_keymap(scratch_buf, "n")):find(function(map)
      return map.lhs:lower() == "<c-c>"
    end)
    assert.is_not_nil(ctrl_c)
    ctrl_c.callback()
    assert.equal(1, killed)

    get_token()
    assert.is_true(wait_until(function()
      return saved_auth().access_token == "access-1"
    end))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A device flow that is never approved logs a timeout
  it("logs a timeout once the device code is never approved", function()
    write_auth(auth { ["Grant Type"] = "Device Authorization" })
    D.replies["https://auth.example.com/device"] = {
      stats = '{"device_code":"dev-1","user_code":"ABCD-EFGH",'
        .. '"verification_url":"https://auth.example.com/activate","interval":0,"expires_in":900}',
    }
    D.replies[TOKEN_URL] = { stats = '{"error":"authorization_pending"}' }
    browser(true)

    get_token()

    assert.is_true(wait_until(function()
      ---@param message string
      return vim.iter(D.messages):any(function(message)
        return message:find("Timeout acquiring device token for config: auth-id", 1, true) ~= nil
      end)
    end))
    assert.is_nil(saved_auth().access_token)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A Response Type setting is added to the authorization request
  it("adds response_type id_token token to the browser's Auth URL", function()
    write_auth(auth { ["Response Type"] = "id_token token" })
    redirect_listener()
    browser(true)

    get_token()

    assert.is_true(wait_until(function()
      return #opened == 1
    end))
    assert.is_truthy(opened[1]:find("response_type=id_token%20token", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: PKCE sends a code challenge that matches the code verifier in the token request
  it("sends a code challenge that is the S256 hash of the verifier the token request sends", function()
    write_auth(auth { PKCE = true })
    redirect_listener()
    browser(true)
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1","expires_in":3600}' }

    get_token()

    assert.is_true(wait_until(function()
      return #opened == 1
    end))
    local challenge = opened[1]:match("code_challenge=([^&]+)")
    assert.is_truthy(opened[1]:find("code_challenge_method=S256", 1, true))
    assert.is_truthy(challenge)

    redirect.on_request("code=abc123")

    assert.is_true(wait_until(function()
      return #sent_to(TOKEN_URL) == 1
    end))
    local verifier = flag_value(sent_to(TOKEN_URL)[1], "-d"):match("code_verifier=([^&]+)")
    assert.is_truthy(verifier)
    -- the digest double accepts the verifier that was sent, so the challenge is its hash
    assert.equal(Crypto.base64_encode("\1\2\3" .. verifier:sub(1, 16)), challenge)
  end)

  -- Outline rows: one it per row of the Examples table.
  -- @scenario specs/behaviours/proto-oauth-flows.feature: A custom parameter is sent only in the requests its Use setting names
  it("sends the audience parameter in the authorization request and the token request for Everywhere", function()
    write_auth(auth {
      ["Custom Request Parameters"] = { audience = { Value = "https://my-audience.example", Use = "Everywhere" } },
      ["Custom Headers"] = { ["X-Tenant"] = "acme" },
    })
    redirect_listener()
    browser(true)
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1","expires_in":3600}' }

    get_token()
    assert.is_true(wait_until(function()
      return #opened == 1
    end))
    redirect.on_request("code=abc123")
    assert.is_true(wait_until(function()
      return #sent_to(TOKEN_URL) == 1
    end))

    local param = "&audience=https%3A%2F%2Fmy-audience.example"
    assert.is_truthy(opened[1]:find(param, 1, true))
    assert.is_truthy(flag_value(sent_to(TOKEN_URL)[1], "-d"):find(param, 1, true))
    assert.is_true(vim.tbl_contains(sent_to(TOKEN_URL)[1], "X-Tenant: acme"))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A custom parameter is sent only in the requests its Use setting names
  it("sends the audience parameter in the authorization request only for In Auth Request", function()
    write_auth(auth {
      ["Custom Request Parameters"] = { audience = { Value = "https://my-audience.example", Use = "In Auth Request" } },
      ["Custom Headers"] = { ["X-Tenant"] = "acme" },
    })
    redirect_listener()
    browser(true)
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1","expires_in":3600}' }

    get_token()
    assert.is_true(wait_until(function()
      return #opened == 1
    end))
    redirect.on_request("code=abc123")
    assert.is_true(wait_until(function()
      return #sent_to(TOKEN_URL) == 1
    end))

    local param = "&audience=https%3A%2F%2Fmy-audience.example"
    assert.is_truthy(opened[1]:find(param, 1, true))
    assert.is_false(flag_value(sent_to(TOKEN_URL)[1], "-d"):find(param, 1, true) ~= nil)
    assert.is_true(vim.tbl_contains(sent_to(TOKEN_URL)[1], "X-Tenant: acme"))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A custom parameter is sent only in the requests its Use setting names
  it("sends the audience parameter in the token request only for In Token Request", function()
    write_auth(auth {
      ["Custom Request Parameters"] = {
        audience = { Value = "https://my-audience.example", Use = "In Token Request" },
      },
      ["Custom Headers"] = { ["X-Tenant"] = "acme" },
    })
    redirect_listener()
    browser(true)
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1","expires_in":3600}' }

    get_token()
    assert.is_true(wait_until(function()
      return #opened == 1
    end))
    redirect.on_request("code=abc123")
    assert.is_true(wait_until(function()
      return #sent_to(TOKEN_URL) == 1
    end))

    local param = "&audience=https%3A%2F%2Fmy-audience.example"
    assert.is_false(opened[1]:find(param, 1, true) ~= nil)
    assert.is_truthy(flag_value(sent_to(TOKEN_URL)[1], "-d"):find(param, 1, true))
    assert.is_true(vim.tbl_contains(sent_to(TOKEN_URL)[1], "X-Tenant: acme"))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: Revoke calls the Revoke URL and removes the stored token data
  it("calls the Revoke URL with the access token and removes the stored token data", function()
    write_auth(auth {}, { access_token = "access-1", refresh_token = "refresh-1", acquired_at = 1700000000 })
    D.replies["https://auth.example.com/revoke"] = { stats = '{"response_code":200}' }

    Oauth.revoke_token("auth-id")

    -- the revoke request is sent once the coroutine that builds it has run, so the test waits for it
    assert.is_true(wait_until(function()
      return #sent_to("https://auth.example.com/revoke") == 1
    end))
    local revoke = sent_to("https://auth.example.com/revoke")
    assert.is_truthy(flag_value(revoke[1], "-d"):find("token=access-1", 1, true))
    assert.is_nil(saved_auth().access_token)
    assert.is_nil(saved_auth().refresh_token)
  end)

  -- Outline rows: one it per grant of the Examples table.
  -- @scenario specs/behaviours/proto-oauth-flows.feature: A token without expires_in gets a lifetime of 10 seconds for every grant type
  it("gives the Authorization Code token a lifetime of 10 seconds when expires_in is missing", function()
    write_auth(auth { ["Grant Type"] = "Authorization Code", ["Redirect URL"] = "https://app.example.com/callback" })
    D.answers["Copy the code from the redirect URL and paste it here: "] = "code-1"
    browser(true)
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1"}' }

    get_token()

    assert.is_true(wait_until(function()
      return saved_auth().access_token == "access-1"
    end))
    assert.equal(10, saved_auth().expires_in)
    assert.equal(1700000000, saved_auth().acquired_at)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A token without expires_in gets a lifetime of 10 seconds for every grant type
  it("gives the Client Credentials token a lifetime of 10 seconds when expires_in is missing", function()
    write_auth(auth { ["Grant Type"] = "Client Credentials", ["Client Secret"] = "secret-1" })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1"}' }

    get_token()

    assert.is_true(wait_until(function()
      return saved_auth().access_token == "access-1"
    end))
    assert.equal(10, saved_auth().expires_in)
    assert.equal(1700000000, saved_auth().acquired_at)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A token without expires_in gets a lifetime of 10 seconds for every grant type
  it("gives the Device Authorization token a lifetime of 10 seconds when expires_in is missing", function()
    write_auth(auth { ["Grant Type"] = "Device Authorization" })
    D.replies["https://auth.example.com/device"] = {
      stats = '{"device_code":"dev-1","user_code":"ABCD-EFGH",'
        .. '"verification_url":"https://auth.example.com/activate","interval":0}',
    }
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1"}' }
    browser(true)

    get_token()

    assert.is_true(wait_until(function()
      return saved_auth().access_token == "access-1"
    end))
    assert.equal(10, saved_auth().expires_in)
    assert.equal(1700000000, saved_auth().acquired_at)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A token without expires_in gets a lifetime of 10 seconds for every grant type
  it("gives the Implicit token a lifetime of 10 seconds when expires_in is missing", function()
    write_auth(auth { ["Grant Type"] = "Implicit", ["Redirect URL"] = "https://app.example.com/callback" })
    D.answers["Copy the code from the redirect URL and paste it here: "] = "token-1"
    browser(true)

    get_token()

    assert.is_true(wait_until(function()
      return saved_auth().acquired_at ~= nil
    end))
    assert.equal(10, saved_auth().expires_in)
    assert.equal(1700000000, saved_auth().acquired_at)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A token without expires_in gets a lifetime of 10 seconds for every grant type
  it("gives the Password token a lifetime of 10 seconds when expires_in is missing", function()
    write_auth(auth { ["Grant Type"] = "Password", Username = "alice", Password = "pw-1", ["Client Secret"] = "s" })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1"}' }

    get_token()

    assert.is_true(wait_until(function()
      return saved_auth().access_token == "access-1"
    end))
    assert.equal(10, saved_auth().expires_in)
    assert.equal(1700000000, saved_auth().acquired_at)
  end)
end)
