-- Unit binding for proto-oauth-browser.feature.
-- Hermetic: the browser sign-in runs through the real auth module, with its coroutine. The browser, the redirect listener,
-- prompts, the spawned Browser CMD and the private env file are doubles. The 30 second redirect timer is held and fired
-- by the test. A request's token variable enters through Oauth.get_token, the function {{$auth.token("auth-id")}} calls.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Oauth = require("kulala.cmd.oauth")
local Shell = require("kulala.cmd.shell_utils")
local Tcp = require("kulala.cmd.tcp")

local D = require("unit.behaviours.doubles")

local ENV_FILE = "/ws/http/http-client.env.json"
local PRIVATE_FILE = "/ws/http/http-client.private.env.json"
local TOKEN_URL = "https://auth.example.com/token"
local REDIRECT_TIMEOUT = 30000

local snapshot, scratch_buf
local held_timers, redirect, opened

-- The auth configuration "auth-id" of the environment dev, with the fields a sign-in needs.
local function auth(fields)
  return vim.tbl_extend("force", {
    ["Grant Type"] = "Authorization Code",
    ["Client ID"] = "client-1",
    ["Client Credentials"] = "none",
    ["Auth URL"] = "https://auth.example.com/authorize",
    ["Token URL"] = TOKEN_URL,
    ["Redirect URL"] = "http://localhost:1234/callback",
    ["Acquire Automatically"] = true,
  }, fields)
end

local function write_auth(config)
  D.files[ENV_FILE] = vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = config } } } }
  D.files[PRIVATE_FILE] = vim.json.encode { dev = { Security = { Auth = {} } } }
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

local function logged(text)
  return vim.iter(D.messages):any(function(message)
    return message:find(text, 1, true) ~= nil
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
  redirect = { started = false, stopped = false }
  stub(Tcp, "server", function(_, port, on_request)
    redirect.started, redirect.port, redirect.on_request = true, port, on_request
    return {
      stop = function()
        redirect.stopped = true
      end,
    }
  end)
end

-- The 30 second redirect timer is held: the test fires it, which is the moment the wait gives up.
local function hold_redirect_timer()
  local new_timer = vim.uv.new_timer
  stub(vim.uv, "new_timer", function()
    local real = new_timer()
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

-- Presses Ctrl-C in the buffer the sign-in uses, as the user does.
local function press_ctrl_c()
  for _, map in ipairs(vim.api.nvim_buf_get_keymap(DB.current_buffer, "n")) do
    if map.lhs:lower() == "<c-c>" and map.callback then map.callback() end
  end
end

local function flag_value(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function get_token()
  Oauth.get_token("access_token", "auth-id")
end

describe("Browser sign-in for OAuth (unit)", function()
  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    -- a request left from an earlier test would make the parameters of the next request wait for a scheduled step
    DB.current_request = nil
    held_timers = {}
    scratch_buf = vim.api.nvim_create_buf(false, true)
    D.bufs[#D.bufs + 1] = scratch_buf
    DB.set_current_buffer(scratch_buf)
    hold_redirect_timer()
    CONFIG.get().initialized = true
  end)

  after_each(function()
    -- ends a sign-in still waiting for its redirect, as the timeout would
    for _, timer in ipairs(held_timers) do
      pcall(timer.fire)
    end
    vim.wait(200, function()
      return false
    end, 5)
    -- a cancelled sign-in leaves its cancel flag set once it has ended; a run with no config clears it
    Oauth.refresh_token_manually("no-config")
    vim.wait(300, function()
      return false
    end, 5)
    snapshot:revert()
    D.reset()
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: The Browser CMD runs with the Auth URL and the Redirect URL
  it("runs the Browser CMD with the Auth URL as its first argument and the Redirect URL as its second", function()
    write_auth(auth { ["Browser CMD"] = "my-browser", ["Redirect URL"] = "http://localhost:1234/callback" })
    redirect_listener()
    local runs = {}
    stub(Shell, "run", function(cmd)
      table.insert(runs, cmd)
      return true
    end)

    get_token()

    assert.is_true(wait_until(function()
      return #runs == 1
    end))
    local run = runs[1]
    assert.is_truthy(run[1]:match("my%-browser$"))
    assert.matches("^https://auth%.example%.com/authorize%?", run[2])
    assert.equal("http://localhost:1234/callback", run[3])
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: A browser that cannot be opened logs a failure
  it("logs Failed to open browser when the default browser cannot be started", function()
    write_auth(auth { ["Redirect URL"] = "http://localhost:1234/callback" })
    redirect_listener()
    browser(nil, "no opener")

    get_token()

    assert.is_true(wait_until(function()
      return logged("Failed to open browser")
    end))
    assert.is_false(redirect.started)
    assert.is_nil(saved_auth().access_token)
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: A Redirect URL that is not localhost asks the user to paste the code
  it("asks the user for the code when the Redirect URL is not localhost", function()
    write_auth(auth { ["Redirect URL"] = "https://app.example.com/callback" })
    D.answers["Copy the code from the redirect URL and paste it here: "] = "pasted-code"
    D.replies[TOKEN_URL] = { stats = '{"access_token":"access-1","expires_in":3600}' }
    browser(true)
    redirect_listener()

    get_token()

    assert.is_true(wait_until(function()
      return saved_auth().access_token == "access-1"
    end))
    assert.is_true(vim.iter(D.events):any(function(event)
      return event == "ask: Copy the code from the redirect URL and paste it here: "
    end))
    assert.is_false(redirect.started)
    local token_cmd = vim.iter(D.sent):find(function(cmd)
      return cmd[#cmd] == TOKEN_URL
    end)
    assert.is_truthy(flag_value(token_cmd, "-d"):find("code=pasted-code", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: A redirect that never arrives gives up after 30 seconds with a timeout error
  it("gives up after 30 seconds with a timeout error when the redirect never arrives", function()
    write_auth(auth { ["Redirect URL"] = "http://localhost:1234" })
    redirect_listener()
    browser(true)

    get_token()

    assert.is_true(wait_until(function()
      return #held_timers == 1
    end))
    assert.equal(REDIRECT_TIMEOUT, held_timers[1].ms)
    assert.is_false(redirect.stopped)

    held_timers[1].fire()

    assert.is_true(wait_until(function()
      return logged("Timeout waiting for authorization code/token for: auth-id")
    end))
    assert.is_true(redirect.stopped)
    assert.is_nil(saved_auth().access_token)
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: Ctrl-C cancels token acquisition and stops the redirect listener
  it("cancels the token acquisition and stops the redirect listener on Ctrl-C", function()
    write_auth(auth { ["Redirect URL"] = "http://localhost:1234" })
    redirect_listener()
    browser(true)

    get_token()

    assert.is_true(wait_until(function()
      return #opened == 1
    end))
    assert.equal("1234", redirect.port)
    assert.is_false(redirect.stopped)

    press_ctrl_c()

    assert.is_true(wait_until(function()
      return logged("Cancelling token acquisition for config: auth-id")
    end))
    assert.is_true(redirect.stopped)
    assert.is_nil(saved_auth().access_token)
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: The access token, refresh token and expiry are saved to the private env file
  it("saves the access token, refresh token and expiry under the auth data of auth-id", function()
    write_auth(auth { ["Grant Type"] = "Password", Username = "alice", Password = "pw-1", ["Client Secret"] = "s" })
    D.replies[TOKEN_URL] = {
      stats = '{"access_token":"access-1","refresh_token":"refresh-1","expires_in":3600}',
    }

    get_token()

    assert.is_true(wait_until(function()
      return saved_auth().access_token == "access-1"
    end))
    assert.equal("refresh-1", saved_auth().refresh_token)
    assert.equal(3600, saved_auth().expires_in)
    assert.equal(1700000000, saved_auth().acquired_at)
  end)
end)
