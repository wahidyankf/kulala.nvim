-- Integration binding for proto-oauth-redirect.feature: real loopback sockets, the real redirect page run by node in a
-- vm sandbox, real files for the environment, and the token request through a stubbed curl. No network is used.
local Cmd = require("kulala.cmd")
local DB = require("kulala.db")
local Oauth = require("kulala.cmd.oauth")
local Tcp = require("kulala.cmd.tcp")
local h = require("test_helper")
local replace = require("test_helper.replace").replace
local revert = require("test_helper.replace").revert

-- The editor's print, from the test helper: the Logger writes through vim.print.
local real_print = h.real_print

-- Runs the page's script in a vm with a fake window and document. The fragment is the URL fragment the browser has.
local NODE_SCRIPT = [==[
const fs = require('fs');
const vm = require('vm');
const page = fs.readFileSync(0, 'utf8');
const script = page.match(/<script>([\s\S]*?)<\/script>/)[1];
const location = { hash: process.argv[1], href: '' };
const body = { innerHTML: '' };
vm.runInNewContext(script, { window: { location }, document: { body } });
process.stdout.write(JSON.stringify({ href: location.href, body: body.innerHTML }));
]==]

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

-- A browser request to the listener: the bytes it answers with, and the body after the header block.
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

local function shown()
  return vim.api.nvim_exec2("messages", { output = true }).output
end

local function write_file(path, content)
  local file = assert(io.open(path, "w"))
  file:write(content)
  file:close()
end

describe("OAuth redirect listener on localhost (integration)", function()
  local dir, real_system, sent, ui_stubbed, blocker

  -- Writes the environment with the configuration "auth-id" and opens a real buffer in the same directory.
  local function set_config(config)
    write_file(
      dir .. "/http-client.env.json",
      vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = config } } } }
    )
    write_file(dir .. "/http-client.private.env.json", vim.json.encode { dev = {} })
    write_file(dir .. "/main.http", "GET https://example.com/login\n")
    local buf = h.create_buf({ "GET https://example.com/login" }, dir .. "/main.http")
    DB.set_current_buffer(buf)
    vim.g.kulala_selected_env = "dev"
  end

  before_each(function()
    vim.print = real_print
    Cmd.queue:reset()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    DB.data, DB.current_buffer = nil, nil
    real_system = vim.system
    ui_stubbed = false
    blocker = nil
    sent = {}
    vim.cmd("messages clear")
  end)

  after_each(function()
    -- the listener of the test stops here, so that its port is free for the other tests and suites
    Tcp.server:stop()
    if blocker and not blocker:is_closing() then blocker:close() end
    blocker = nil
    Cmd.queue:reset()
    vim.system = real_system
    if ui_stubbed then
      revert(vim.ui, "open")
      ui_stubbed = false
    end
    h.delete_all_bufs()
    DB.data, DB.current_buffer = nil, nil
    vim.g.kulala_selected_env = nil
    vim.fn.delete(dir, "rf")
  end)

  -- Runs the Authorization Code flow with a real listener; the browser answers come from real sockets.
  local function run_code_flow(port)
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Authorization Code",
      ["Client ID"] = "client-id",
      ["Redirect URL"] = "http://localhost:" .. port .. "/cb",
      ["Auth URL"] = "https://auth.example.com/authorize",
      ["Token URL"] = "https://auth.example.com/token",
    }
    stub(vim.ui, "open", true) -- no browser is started; the test is the browser
    ui_stubbed = true
    replace(vim, "system", function(cmd, _, on_exit)
      table.insert(sent, cmd)
      if on_exit then
        on_exit { code = 0, signal = 0, stdout = '{"access_token":"tok-1","expires_in":3600}', stderr = "" }
      end
      return {
        wait = function()
          return {}
        end,
        kill = function() end,
      }
    end)

    Oauth.acquire_token_manually("auth-id")
    local listening = vim.wait(3000, function()
      return shown():find("Server listening for code/token on 127.0.0.1:" .. port, 1, true) ~= nil
    end, 5)
    assert.is_true(listening, shown())
  end

  -- Holds 127.0.0.1:8080 for one test, as another program would. When another program already holds 8080, the port is
  -- held either way, so the test asserts the same outcome. A bind that fails for any other reason fails the test.
  local function hold_8080()
    local tcp = assert(vim.uv.new_tcp())
    local ok, err = tcp:bind("127.0.0.1", 8080)
    if ok then
      ok, err = tcp:listen(1, function() end)
    end
    if ok then
      blocker = tcp
      return
    end
    tcp:close()
    assert(
      err and err:find("EADDRINUSE", 1, true),
      "8080 is neither held by the test nor by another program: " .. tostring(err)
    )
  end

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener binds to the Redirect URL port or to 8080
  it("binds the listener to the Redirect URL port and answers a browser on it", function()
    local port = free_port()
    -- The listener stays up only while the sign-in waits for it, so the browser goes through the real flow.
    run_code_flow(port)

    assert.equal("OK\n", browser_get(port, "/cb?state=xyz"))
    assert.equal("Code/Token received.  You can close the browser now.\n", browser_get(port, "/cb?code=abc123"))
    assert.is_true(vim.wait(3000, function()
      return #sent > 0
    end, 5))
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener binds to the Redirect URL port or to 8080
  it("reports a Redirect URL port that is taken, and the listener cannot bind it", function()
    local port = free_port()
    blocker = assert(vim.uv.new_tcp())
    assert(blocker:bind("127.0.0.1", port))
    assert(blocker:listen(1, function() end))
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Authorization Code",
      ["Client ID"] = "client-id",
      ["Redirect URL"] = "http://localhost:" .. port .. "/cb",
      ["Auth URL"] = "https://auth.example.com/authorize",
    }

    Oauth.receive_code("auth-id")

    local out = shown()
    -- Linux reports the clash at bind or at listen, depending on the socket options: both are the warning.
    assert.is_not_nil(out:find("TCP server failed to ", 1, true), out)
    assert.is_not_nil(out:find("127.0.0.1:" .. port .. " (EADDRINUSE", 1, true), out)
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener reports port 8080 as taken when the Redirect URL has no port
  it("tries port 8080 when the Redirect URL has no port, and reports 8080 as taken when it is held", function()
    hold_8080()
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Authorization Code",
      ["Client ID"] = "client-id",
      ["Redirect URL"] = "http://localhost/cb",
      ["Auth URL"] = "https://auth.example.com/authorize",
    }

    Oauth.receive_code("auth-id")

    local out = shown()
    assert.is_not_nil(out:find("TCP server failed to ", 1, true), out)
    assert.is_not_nil(out:find("127.0.0.1:8080 (EADDRINUSE", 1, true), out)
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect page passes on a token or says none was found
  it("passes the fragment on to the listener when the page has an access token", function()
    local server = Tcp.server("127.0.0.1", 0, function() end)
    assert.is_truthy(server)
    local page = browser_get(server.server:getsockname().port, "/")
    local run = vim.system({ "node", "-e", NODE_SCRIPT, "#access_token=abc1" }, { stdin = page, text = true }):wait()

    assert.equal(0, run.code, run.stderr)
    assert.equal("/?access_token=abc1", vim.json.decode(run.stdout).href)
    server:stop()
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect page passes on a token or says none was found
  it("shows that no access token was found when the URL has no fragment", function()
    local server = Tcp.server("127.0.0.1", 0, function() end)
    assert.is_truthy(server)
    local page = browser_get(server.server:getsockname().port, "/")
    local run = vim.system({ "node", "-e", NODE_SCRIPT, "" }, { stdin = page, text = true }):wait()

    assert.equal(0, run.code, run.stderr)
    assert.equal("<p>No access token found in URL fragment.</p>", vim.json.decode(run.stdout).body)
    server:stop()
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: A redirect with a code is confirmed and any other redirect gets OK
  it("answers a redirect that carries a code with the confirmation text and any other redirect with OK", function()
    local port = free_port()
    run_code_flow(port)

    assert.equal("OK\n", browser_get(port, "/cb?state=xyz"))
    assert.equal("Code/Token received.  You can close the browser now.\n", browser_get(port, "/cb?code=abc123"))

    vim.wait(3000, function()
      return #sent > 0
    end, 5)
    assert.is_true(vim.iter(sent):any(function(cmd)
      return vim.tbl_contains(cmd, "https://auth.example.com/token")
    end))
  end)
end)
