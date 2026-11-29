-- End-to-end examples for proto-oauth-browser.feature. The browser is a real program that the plugin starts. It visits the
-- Auth URL with curl, which follows the loopback provider's redirect to the plugin's own redirect listener, as a browser
-- does. A test asserts what the browser received and the token the plugin saved.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

describe("end-to-end: browser sign-in for OAuth", function()
  local server, scratch, restore_path, mark_dir

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    P.restore_prints()
    if restore_path then restore_path() end
    if mark_dir then vim.fn.delete(mark_dir, "rf") end
    server, scratch, restore_path, mark_dir = nil, nil, nil, nil
  end)

  ---The provider of an Authorization Code sign-in: the Auth URL redirects the browser back with a code, and the token
  ---endpoint returns a token and a refresh token.
  local function provider(redirect, token)
    return P.provider {
      ["GET /authorize"] = { status = 302, headers = { Location = redirect .. "?code=abc123&state=xyz" }, body = "" },
      ["POST /token"] = P.json_route(
        token or { access_token = "access-1", refresh_token = "refresh-1", expires_in = 3600 }
      ),
      ["GET /api"] = { status = 200, body = "api ok" },
    }
  end

  local function code_config(redirect, browser_path, extra)
    return vim.tbl_extend("force", {
      ["Grant Type"] = "Authorization Code",
      ["Client ID"] = "client-1",
      ["Auth URL"] = server.url("/authorize"),
      ["Token URL"] = server.url("/token"),
      ["Redirect URL"] = redirect,
      ["Browser CMD"] = browser_path,
    }, extra or {})
  end

  -- @scenario specs/behaviours/proto-oauth-browser.feature: The Browser CMD runs with the Auth URL and the Redirect URL
  it("runs the Browser CMD with the Auth URL and the Redirect URL", function()
    local port = P.free_port()
    local redirect = "http://localhost:" .. port .. "/callback"
    server = provider(redirect)
    local browser, args =
      P.browser(P.new_dir(), { 'curl -s -L --retry 10 --retry-connrefused --retry-delay 0 "$1" -o /dev/null' })
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = code_config(redirect, browser) })

    P.run_current()

    local lines = P.lines(args)
    assert.is_not_nil(lines[1]:find(server.url("/authorize"), 1, true))
    assert.are.equal(redirect, lines[2])
    assert.are.equal("Bearer access-1", server.requests[#server.requests].headers.authorization)
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: A browser that cannot be opened logs a failure
  it("logs a failure when the default browser cannot be started", function()
    local port = P.free_port()
    server = provider("http://localhost:" .. port .. "/callback")
    -- PATH is an empty folder: the flow needs no tool before the browser step, and no opener can start. The pinned
    -- runtime's vim/ui.lua tries these names on Linux, in this order: xdg-open, wslview, explorer.exe and lemonade.
    restore_path = P.isolate_path {}
    for _, opener in ipairs { "xdg-open", "wslview", "explorer.exe", "lemonade" } do
      assert.are.equal(0, vim.fn.executable(opener), opener .. " is still found on the test PATH")
    end
    local config = code_config("http://localhost:" .. port .. "/callback", nil, { ["Browser CMD"] = nil })
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = config })

    local mark = P.mark()
    require("kulala").run()
    P.wait_message("Failed to open browser", mark)
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: A Redirect URL that is not localhost asks the user to paste the code
  it("asks the user to paste the code when the Redirect URL is not localhost", function()
    local opener, opened = P.system_opener(P.new_dir())
    restore_path = P.prepend_path(opener)
    server = provider("https://app.example.com/callback")
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = code_config("https://app.example.com/callback", nil, { ["Browser CMD"] = nil }),
    })

    -- The prompt reads what the user types, so the test types the code the redirect would have carried.
    helper.type_at_prompt("abc123")
    P.run_current()

    assert.is_not_nil(P.read(opened):find(server.url("/authorize"), 1, true))
    local token_request = P.form(P.find_request(server, "POST", "/token").body)
    assert.are.equal("abc123", token_request.code)
    assert.are.equal("Bearer access-1", server.requests[#server.requests].headers.authorization)
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: A redirect that never arrives gives up after 30 seconds with a timeout error
  it("gives up after 30 seconds with a timeout error when the redirect never arrives", function()
    local port = P.free_port()
    local redirect = "http://localhost:" .. port .. "/callback"
    server = provider(redirect)
    local browser = P.browser(P.new_dir(), {})
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = code_config(redirect, browser) })

    -- The timeout runs on a libuv timer, a fast event, where Logger writes with io.write rather than vim.print, so the
    -- line never reaches :messages. This test reads the output the plugin writes.
    local output = P.record_output()
    local started = vim.uv.hrtime()
    require("kulala").run()
    helper.wait_for("the timeout to be printed", function()
      local text = table.concat(output, "\n")
      return text:find("Timeout waiting for authorization code/token for: auth-id", 1, true) ~= nil
    end, 40000)

    local seconds = (vim.uv.hrtime() - started) / 1e9
    assert.is_true(seconds >= 29, ("the timeout came after %.1f seconds"):format(seconds))
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: Ctrl-C cancels token acquisition and stops the redirect listener
  it("cancels token acquisition and frees the redirect port on Ctrl-C", function()
    local port = P.free_port()
    local redirect = "http://localhost:" .. port .. "/callback"
    server = provider(redirect)
    local browser = P.browser(P.new_dir(), {})
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = code_config(redirect, browser) })

    local mark = P.mark()
    require("kulala").run()
    P.wait_message("Server listening for code/token on 127.0.0.1:" .. port, mark)
    vim.api.nvim_feedkeys(vim.keycode("<C-c>"), "mx", false)
    P.wait_message("Cancelling token acquisition for config: auth-id", mark)

    local probe =
      vim.system({ "curl", "-s", "--max-time", "3", "-o", "/dev/null", "http://127.0.0.1:" .. port .. "/" }):wait()
    assert.are.equal(7, probe.code) -- curl: connection refused, so nothing listens on the port
  end)

  -- @scenario specs/behaviours/proto-oauth-browser.feature: The access token, refresh token and expiry are saved to the private env file
  it("saves the access token, refresh token and expiry to the private env file", function()
    local port = P.free_port()
    local redirect = "http://localhost:" .. port .. "/callback"
    server = provider(redirect)
    local browser =
      P.browser(P.new_dir(), { 'curl -s -L --retry 10 --retry-connrefused --retry-delay 0 "$1" -o /dev/null' })
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = code_config(redirect, browser) })

    P.run_current()

    P.wait_saved_token(scratch)
    local saved = P.read_json(scratch .. "/http-client.private.env.json").dev.Security.Auth["auth-id"].auth_data
    assert.are.equal("access-1", saved.access_token)
    assert.are.equal("refresh-1", saved.refresh_token)
    assert.are.equal(3600, saved.expires_in)
    assert.is_number(saved.acquired_at)
  end)
end)
