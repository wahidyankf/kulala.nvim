-- End-to-end examples for proto-oauth-redirect.feature. The plugin starts its own loopback listener for the redirect. A test
-- sends the redirect with curl, as a browser does, and asserts the reply that the browser receives.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

---Whether another process holds a loopback port, so the plugin cannot listen on it. The probe binds and listens, as
---the plugin does, because a bind alone can succeed on a port that another socket listens on.
local function port_busy(port)
  local probe = assert(vim.uv.new_tcp())
  local busy = not (probe:bind("127.0.0.1", port) and probe:listen(8, function() end))
  probe:close()
  return busy
end

---Holds a loopback port with a listening socket, as another program would.
---@return function that releases the port
local function hold_port(port)
  local blocker = assert(vim.uv.new_tcp())
  assert(blocker:bind("127.0.0.1", port))
  assert(blocker:listen(8, function() end))
  return function()
    if not blocker:is_closing() then blocker:close() end
  end
end

---Sends a request to the listener with curl, and returns the body the listener answered.
local function send_redirect(url)
  return vim.system({ "curl", "-s", "--max-time", "5", url }, { text = true }):wait().stdout
end

describe("end-to-end: OAuth redirect listener on localhost", function()
  local server, scratch, release_port

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    P.restore_prints()
    if release_port then release_port() end
    server, scratch, release_port = nil, nil, nil
  end)

  ---A provider that answers the token request. The browser does not open in these tests, so the Auth URL is not served.
  local function provider()
    return P.provider {
      ["POST /token"] = P.json_route { access_token = "access-1", expires_in = 3600 },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
  end

  local function code_config(redirect)
    return {
      ["Grant Type"] = "Authorization Code",
      ["Client ID"] = "client-1",
      ["Auth URL"] = server.url("/authorize"),
      ["Token URL"] = server.url("/token"),
      ["Redirect URL"] = redirect,
      ["Browser CMD"] = P.browser(P.new_dir(), {}),
    }
  end

  ---Starts a sign-in whose browser is a no-op, so the plugin waits for the redirect, and returns the mark.
  local function start_sign_in(redirect)
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = code_config(redirect) })
    local mark = P.mark()
    require("kulala").run()
    return mark
  end

  ---Waits until the plugin has saved the token that the provider returned.
  local function wait_for_saved_token()
    helper.wait_for("the token to be saved", function()
      return P.find_request(server, "POST", "/token") ~= nil
    end, 10000)
    helper.wait_for("the access token in the private env file", function()
      local saved = P.read_json(scratch .. "/http-client.private.env.json")
      return saved.dev and saved.dev.Security.Auth["auth-id"].auth_data.access_token == "access-1"
    end, 10000)
  end

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener binds to the Redirect URL port or to 8080
  it("binds the Redirect URL port and accepts a redirect there", function()
    local port = P.free_port()
    local mark = start_sign_in("http://localhost:" .. port .. "/cb")

    P.wait_message("Server listening for code/token on 127.0.0.1:" .. port, mark)
    local reply = send_redirect("http://127.0.0.1:" .. port .. "/cb?code=abc123")

    assert.is_not_nil(reply:find("Code/Token received", 1, true))
    wait_for_saved_token()
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener binds to the Redirect URL port or to 8080
  it("binds port 8080 when the Redirect URL has no port, or shows the attempt when 8080 is held", function()
    -- Probed before the sign-in starts the listener, so the probe sees only what another process holds.
    local held_by_other = port_busy(8080)
    local mark = start_sign_in("http://localhost/cb")

    if held_by_other then
      io.write("note: port 8080 is held by another process; the row checked the attempt on 8080 only\n")
      P.wait_message("TCP server failed to listen on 127.0.0.1:8080 (", mark)
    else
      io.write("note: port 8080 is free; the row checked that the listener accepts redirects on 8080\n")
      P.wait_message("Server listening for code/token on 127.0.0.1:8080", mark)
      local reply = send_redirect("http://127.0.0.1:8080/cb?code=abc123")

      assert.is_not_nil(reply:find("Code/Token received", 1, true))
      wait_for_saved_token()
    end
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener binds to the Redirect URL port or to 8080
  it("warns when the Redirect URL port is taken and the listener cannot bind it", function()
    local port = P.free_port()
    release_port = hold_port(port)
    local mark = start_sign_in("http://localhost:" .. port .. "/cb")

    P.wait_message("TCP server failed to listen on 127.0.0.1:" .. port .. " (EADDRINUSE", mark)
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: A redirect with a code is confirmed and any other redirect gets OK
  it("answers a redirect with a code with the text Code/Token received, and saves the token", function()
    local port = P.free_port()
    local mark = start_sign_in("http://localhost:" .. port .. "/cb")

    P.wait_message("Server listening for code/token on 127.0.0.1:" .. port, mark)
    local reply = send_redirect("http://127.0.0.1:" .. port .. "/cb?code=abc123")

    assert.is_not_nil(reply:find("Code/Token received", 1, true))
    wait_for_saved_token()
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: A redirect with a code is confirmed and any other redirect gets OK
  it("answers any other redirect with OK and keeps waiting for the code", function()
    local port = P.free_port()
    local mark = start_sign_in("http://localhost:" .. port .. "/cb")

    P.wait_message("Server listening for code/token on 127.0.0.1:" .. port, mark)
    local reply = send_redirect("http://127.0.0.1:" .. port .. "/cb?state=xyz")

    assert.are.equal("OK", vim.trim(reply))
    assert.is_nil(P.find_request(server, "POST", "/token"))
    send_redirect("http://127.0.0.1:" .. port .. "/cb?code=abc123")
    wait_for_saved_token()
  end)
end)
