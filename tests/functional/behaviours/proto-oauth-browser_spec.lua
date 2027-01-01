-- Integration binding for proto-oauth-browser.feature: the real auth module, real environment files, a real Browser CMD
-- process, a real loopback listener on port 1234, and the real default browser launcher. The token request goes through
-- the curl stub, and the browser is the test: it sends the redirect over a real socket.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Oauth = require("kulala.cmd.oauth")

local h = require("test_helper")
local replace = require("test_helper.replace").replace

local TOKEN_URL = "https://auth.example.com/token"
-- The redirect port of each test: a port that nothing listens on when the test starts, so no other suite's port is taken.
local REDIRECT_PORT

local function free_port()
  local probe = assert(vim.uv.new_tcp())
  assert(probe:bind("127.0.0.1", 0))
  local port = probe:getsockname().port
  probe:close()
  return port
end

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

-- A browser request to the listener: the body of its answer.
-- True when something accepts connections on the port.
local function port_open(port)
  local result
  local client = assert(vim.uv.new_tcp())
  client:connect("127.0.0.1", port, function(err)
    result = err == nil
    client:close()
  end)
  vim.wait(1000, function()
    return result ~= nil
  end, 10)
  return result == true
end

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
describe("Browser sign-in for OAuth, integration", function()
  local curl, system, dir, sent, turns, snapshot, real_input, real_path, saved_options

  local function auth_config(fields)
    return vim.tbl_extend("force", {
      ["Grant Type"] = "Authorization Code",
      ["Client ID"] = "client-1",
      ["Client Credentials"] = "none",
      ["Auth URL"] = "https://auth.example.com/authorize",
      ["Token URL"] = TOKEN_URL,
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

  local function on_call(job)
    local cmd = job.args.cmd
    local url = cmd[#cmd]
    table.insert(sent, cmd)
    local queue = turns[url]
    if queue then curl.url_mappings[url] = { stats = #queue > 1 and table.remove(queue, 1) or queue[1] } end
    curl.request(job)
  end

  -- Presses Ctrl-C in the buffer the sign-in uses, as the user does.
  local function press_ctrl_c()
    if not (DB.current_buffer and vim.api.nvim_buf_is_valid(DB.current_buffer)) then return end
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(DB.current_buffer, "n")) do
      if map.lhs:lower() == "<c-c>" and map.callback then pcall(map.callback) end
    end
  end

  -- Ends a sign-in that still waits for its redirect, and clears the cancel flag it leaves behind.
  local function cancel_flow()
    press_ctrl_c()
    Oauth.refresh_token_manually("no-config")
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
    real_path = vim.env.PATH
    DB.data, DB.current_buffer = nil, nil
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    sent, turns = {}, {}
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    system = h.System.stub({ "curl" }, { on_call = on_call })
    REDIRECT_PORT = free_port()
    vim.cmd("messages clear")
  end)

  after_each(function()
    CONFIG.options = saved_options
    output.reset()
    cancel_flow()
    snapshot:revert()
    vim.fn.input = real_input
    vim.env.PATH = real_path
    curl.reset()
    system.reset()
    h.delete_all_bufs()
    DB.data, DB.current_buffer = nil, nil
    vim.g.kulala_selected_env = nil
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: The Browser CMD runs with the Auth URL and the Redirect URL
  it("runs the Browser CMD with the Auth URL as its first argument and the Redirect URL as its second", function()
    -- a real process records the arguments it is given
    local args_file = dir .. "/browser-args.txt"
    local browser_cmd = dir .. "/my-browser"
    write_file(browser_cmd, '#!/bin/sh\nprintf \'%s\\n\' "$1" "$2" > \'' .. args_file .. "'\n")
    vim.fn.setfperm(browser_cmd, "rwxr-xr-x")
    set_config(auth_config {
      ["Browser CMD"] = browser_cmd,
      ["Redirect URL"] = "http://localhost:" .. REDIRECT_PORT .. "/callback",
    })

    Oauth.get_token("access_token", "auth-id")

    -- the script writes its two arguments one after the other, so the test waits until both are there
    assert.is_true(vim.wait(5000, function()
      return vim.uv.fs_stat(args_file) ~= nil and #vim.fn.readfile(args_file) == 2
    end, 10))
    local args = vim.fn.readfile(args_file)
    assert.matches("^https://auth%.example%.com/authorize%?", args[1])
    assert.equal("http://localhost:" .. REDIRECT_PORT .. "/callback", args[2])
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: A browser that cannot be opened logs a failure
  it("logs Failed to open browser when the default browser cannot be started", function()
    -- with no xdg-open on the search path, the default browser launcher cannot start
    local empty_bin = dir .. "/empty-bin"
    vim.fn.mkdir(empty_bin, "p")
    vim.env.PATH = empty_bin
    set_config(auth_config { ["Redirect URL"] = "http://localhost:" .. REDIRECT_PORT .. "/callback" })

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(wait_for("Failed to open browser"))
    assert.is_nil(saved_auth().access_token)
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: A Redirect URL that is not localhost asks the user to paste the code
  it("asks the user for the code when the Redirect URL is not localhost", function()
    set_config(auth_config { ["Redirect URL"] = "https://app.example.com/callback" })
    reply(TOKEN_URL, '{"access_token":"access-1","expires_in":3600}')
    stub(vim.ui, "open", true)
    local prompts = {}
    replace(vim.fn, "input", function(prompt)
      table.insert(prompts, prompt)
      return "code-9"
    end)

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(vim.wait(5000, function()
      return saved_auth().access_token == "access-1"
    end, 10))
    assert.equal("Copy the code from the redirect URL and paste it here: ", prompts[1])
    assert.is_truthy(flag_value(sent_to(TOKEN_URL)[1], "-d"):find("code=code-9", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: A redirect that never arrives gives up after 30 seconds with a timeout error
  it("gives up after 30 seconds with a timeout error when the redirect never arrives", function()
    set_config(auth_config { ["Redirect URL"] = "http://localhost:" .. REDIRECT_PORT })
    stub(vim.ui, "open", true)

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(wait_for("Server listening for code/token on 127.0.0.1:" .. REDIRECT_PORT))
    local started = vim.uv.now()
    assert.is_true(vim.wait(35000, function()
      return shown():find("Timeout waiting for authorization code/token for: auth-id", 1, true) ~= nil
    end, 100))
    assert.is_true(vim.uv.now() - started >= 29000)
    assert.is_false(port_open(REDIRECT_PORT))
    assert.is_nil(saved_auth().access_token)
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: Ctrl-C cancels token acquisition and stops the redirect listener
  it("cancels the token acquisition and stops the redirect listener on Ctrl-C", function()
    set_config(auth_config { ["Redirect URL"] = "http://localhost:" .. REDIRECT_PORT })
    stub(vim.ui, "open", true)

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(wait_for("Server listening for code/token on 127.0.0.1:" .. REDIRECT_PORT))
    assert.is_true(port_open(REDIRECT_PORT))

    press_ctrl_c()

    assert.is_true(wait_for("Cancelling token acquisition for config: auth-id"))
    assert.is_true(vim.wait(3000, function()
      return not port_open(REDIRECT_PORT)
    end, 100))
    assert.is_nil(saved_auth().access_token)
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: The access token, refresh token and expiry are saved to the private env file
  it("saves the access token, refresh token and expiry under the auth data of auth-id", function()
    set_config(
      auth_config { ["Grant Type"] = "Password", Username = "alice", Password = "pw-1", ["Client Secret"] = "s" }
    )
    reply(TOKEN_URL, '{"access_token":"access-1","refresh_token":"refresh-1","expires_in":3600}')

    Oauth.get_token("access_token", "auth-id")

    assert.is_true(vim.wait(5000, function()
      return saved_auth().access_token == "access-1"
    end, 10))
    assert.equal("refresh-1", saved_auth().refresh_token)
    assert.equal(3600, saved_auth().expires_in)
    assert.is_number(saved_auth().acquired_at)
  end)
end)
