-- End-to-end examples for proto-oauth-redirect.feature. The plugin starts its own loopback listener for the redirect. A test
-- sends the redirect with curl, as a browser does, and asserts the reply that the browser receives.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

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

---Holds 127.0.0.1:8080 with a listening socket, as another program would. When another program already holds 8080, no
---socket is opened here, since the port is held either way. A bind that fails for any other reason fails the test.
---@return function that releases the port
local function hold_8080()
  local blocker = assert(vim.uv.new_tcp())
  local ok, err = blocker:bind("127.0.0.1", 8080)
  if ok then
    ok, err = blocker:listen(8, function() end)
  end
  if ok then
    return function()
      if not blocker:is_closing() then blocker:close() end
    end
  end
  blocker:close()
  assert(
    err and err:find("EADDRINUSE", 1, true),
    "8080 is neither held by the test nor by another program: " .. tostring(err)
  )
  return function() end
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
      local saved = assert(P.read_json(scratch .. "/http-client.private.env.json"))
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

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener reports port 8080 as taken when the Redirect URL has no port
  it("tries port 8080 when the Redirect URL has no port, and reports 8080 as taken when it is held", function()
    release_port = hold_8080()
    local mark = start_sign_in("http://localhost/cb")

    P.wait_message("TCP server failed to listen on 127.0.0.1:8080 (", mark)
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
