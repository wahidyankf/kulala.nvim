-- End-to-end examples for proto-oauth-flows.feature. The grant flows run against a loopback provider that answers the
-- token and device endpoints. The browser and the system opener are real programs that the plugin starts, and each test
-- asserts what they received and what the provider received.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")
local replace = require("test_helper.replace").replace

describe("end-to-end: OAuth grant flow steps", function()
  local server, scratch, restore_path, restore_setreg

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    if restore_setreg then restore_setreg() end
    restore_setreg = nil
    helper.finish(server, scratch)
    if restore_path then restore_path() end
    server, scratch, restore_path = nil, nil, nil
  end)

  ---Counts the requests the provider received for a path.
  local function count_path(path)
    local n = 0
    for _, request in ipairs(server.requests) do
      if request.path == path then n = n + 1 end
    end
    return n
  end

  ---A provider for the Authorization Code grant: /authorize redirects the browser back with a code.
  local function code_provider(redirect, token)
    return P.provider {
      ["GET /authorize"] = { status = 302, headers = { Location = redirect .. "?code=abc123" }, body = "" },
      ["POST /token"] = P.json_route(token or { access_token = "token-1", expires_in = 3600 }),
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

  ---A provider for the Device Authorization grant. The token endpoint answers with the reply that token_reply gives for
  ---the number of token requests so far, counting the current one.
  local function device_provider(token_reply)
    return P.provider {
      ["POST /device"] = function()
        return P.json_route {
          device_code = "dev-1",
          user_code = "ABCD-EFGH",
          verification_url = server.url("/verify"),
          interval = 1,
          expires_in = 60,
        }
      end,
      ["POST /token"] = function()
        return token_reply(count_path("/token"))
      end,
      ["GET /api"] = { status = 200, body = "api ok" },
    }
  end

  local function device_config(extra)
    return vim.tbl_extend("force", {
      ["Grant Type"] = "Device Authorization",
      ["Client ID"] = "client-1",
      ["Device Auth URL"] = server.url("/device"),
      ["Token URL"] = server.url("/token"),
    }, extra or {})
  end

  -- @scenario specs/behaviours/proto-oauth-flows.feature: The Authorization Code grant opens the browser and waits for the redirect
  it("opens the browser at the Auth URL and waits for the redirect before sending the request", function()
    local port = P.free_port()
    local redirect = "http://localhost:" .. port .. "/callback"
    server = code_provider(redirect)
    local browser, args =
      P.browser(P.new_dir(), { 'curl -s -L --retry 10 --retry-connrefused --retry-delay 0 "$1" -o /dev/null' })
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = code_config(redirect, browser) })

    P.run_current()

    assert.is_not_nil(P.lines(args)[1]:find(server.url("/authorize"), 1, true))
    local order = vim.tbl_map(function(request)
      return request.path
    end, server.requests)
    assert.are.same({ "/authorize", "/token", "/api" }, order)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: The device flow shows the user code, copies it, and polls for the token
  it("shows the user code, copies it, and polls the token URL until the token is returned", function()
    local opener, opened = P.system_opener(P.new_dir())
    restore_path = P.prepend_path(opener)
    server = device_provider(function(n)
      if n < 2 then return P.json_route({ error = "authorization_pending" }, 400) end
      return P.json_route { access_token = "dev-token-1", expires_in = 3600 }
    end)
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = device_config() })
    local mark = P.mark()
    -- Headless Neovim has no clipboard tool, so the copy is observed as the write to the + register. A provider set
    -- here would be ignored when another spec has used a register first, so the write is recorded instead.
    local copied = {}
    local real_setreg = vim.fn.setreg
    replace(vim.fn, "setreg", function(name, value, ...)
      if name == "+" then copied[#copied + 1] = value end
      return real_setreg(name, value, ...)
    end)
    restore_setreg = function()
      vim.fn.setreg = real_setreg
    end

    P.run_current()

    P.wait_message("Verification code: ABCD-EFGH is copied to clipboard", mark)
    assert.is_not_nil(P.read(opened):find(server.url("/verify"), 1, true))
    assert.are.same({ "ABCD-EFGH" }, copied)
    assert.are.equal(2, count_path("/token"))
    assert.are.equal("Bearer dev-token-1", server.requests[#server.requests].headers.authorization)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A device flow that is never approved logs a timeout
  it("logs a timeout when the device code is never approved", function()
    local opener = P.system_opener(P.new_dir())
    restore_path = P.prepend_path(opener)
    server = device_provider(function()
      return P.json_route({ error = "authorization_pending" }, 400)
    end)
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = device_config() })
    local mark = P.mark()

    require("kulala").run()
    P.wait_message("Timeout acquiring device token for config: auth-id", mark, 30000)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A Response Type setting is added to the authorization request
  it("adds the Response Type setting to the authorization request", function()
    local port = P.free_port()
    local redirect = "http://localhost:" .. port .. "/callback"
    server = code_provider(redirect)
    local browser, args = P.browser(
      P.new_dir(),
      { 'curl -s --retry 10 --retry-connrefused --retry-delay 0 "' .. redirect .. '?code=abc123" -o /dev/null' }
    )
    scratch = P.open_request(
      P.bearer_lines(server.url("/api")),
      { config = code_config(redirect, browser, { ["Response Type"] = "id_token token" }) }
    )

    P.run_current()

    assert.is_not_nil(P.lines(args)[1]:find("response_type=id_token%20token", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: PKCE sends a code challenge that matches the code verifier in the token request
  it("sends a code challenge that is the S256 hash of the code verifier in the token request", function()
    local port = P.free_port()
    local redirect = "http://localhost:" .. port .. "/callback"
    server = code_provider(redirect)
    local browser, args =
      P.browser(P.new_dir(), { 'curl -s -L --retry 10 --retry-connrefused --retry-delay 0 "$1" -o /dev/null' })
    scratch =
      P.open_request(P.bearer_lines(server.url("/api")), { config = code_config(redirect, browser, { PKCE = true }) })

    P.run_current()

    local challenge = P.lines(args)[1]:match("code_challenge=([^&%s]+)")
    assert.is_not_nil(challenge)
    assert.is_not_nil(P.lines(args)[1]:find("code_challenge_method=S256", 1, true))
    local verifier = P.form(P.find_request(server, "POST", "/token").body).code_verifier
    assert.are.equal(P.base64url(P.sha256(verifier)), challenge)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A custom parameter is sent only in the requests its Use setting names
  for _, row in ipairs {
    { use = "Everywhere", in_auth = true, in_token = true },
    { use = "In Auth Request", in_auth = true, in_token = false },
    { use = "In Token Request", in_auth = false, in_token = true },
  } do
    it("sends the audience parameter with the Use setting " .. row.use, function()
      local port = P.free_port()
      local redirect = "http://localhost:" .. port .. "/callback"
      server = code_provider(redirect)
      local browser, args =
        P.browser(P.new_dir(), { 'curl -s -L --retry 10 --retry-connrefused --retry-delay 0 "$1" -o /dev/null' })
      local extra = {
        ["Custom Request Parameters"] = {
          audience = { Value = "https://my-audience.example", Use = row.use },
        },
        ["Custom Headers"] = { ["X-Tenant"] = "acme" },
      }
      scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = code_config(redirect, browser, extra) })

      P.run_current()

      local in_auth = P.lines(args)[1]:find("audience=https%3A%2F%2Fmy-audience.example", 1, true) ~= nil
      local token = assert(P.find_request(server, "POST", "/token"))
      local in_token = P.form(token.body).audience == "https://my-audience.example"
      assert.are.equal(row.in_auth, in_auth)
      assert.are.equal(row.in_token, in_token)
      assert.are.equal("acme", token.headers["x-tenant"])
    end)
  end

  -- @scenario specs/behaviours/proto-oauth-flows.feature: Revoke calls the Revoke URL and removes the stored token data
  it("calls the Revoke URL with the access token and removes the token data", function()
    server = P.provider {
      ["POST /revoke"] = { status = 200, body = "{}" },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = { ["Client ID"] = "client-1", ["Revoke URL"] = server.url("/revoke") },
      auth_data = {
        access_token = "access-1",
        refresh_token = "refresh-1",
        acquired_at = os.time(),
        expires_in = 3600,
      },
    })
    require("kulala.db").set_current_buffer()

    require("kulala.cmd.oauth").revoke_token("auth-id")

    helper.wait_for("the revoke request", function()
      return P.find_request(server, "POST", "/revoke") ~= nil
    end)
    assert.are.equal("access-1", P.form(P.find_request(server, "POST", "/revoke").body).token)
    local saved = P.read_json(scratch .. "/http-client.private.env.json").dev.Security.Auth["auth-id"].auth_data
    assert.is_nil(saved.access_token)
    assert.is_nil(saved.refresh_token)
  end)

  ---Runs a sign-in with the grant given, where the token response has no expires_in, and returns the saved data.
  local function token_without_expiry(grant)
    local token = { access_token = "token-1" }
    if grant == "Authorization Code" or grant == "Implicit" then
      local port = P.free_port()
      local redirect = "http://localhost:" .. port .. "/callback"
      server = code_provider(redirect, token)
      local reply = grant == "Implicit" and "?access_token=implicit-1" or "?code=abc123"
      local browser = P.browser(
        P.new_dir(),
        { 'curl -s --retry 10 --retry-connrefused --retry-delay 0 "' .. redirect .. reply .. '" -o /dev/null' }
      )
      local config = code_config(redirect, browser, { ["Grant Type"] = grant })
      if grant == "Implicit" then config["Auth URL"] = server.url("/authorize") end
      scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = config })
    elseif grant == "Device Authorization" then
      local opener = P.system_opener(P.new_dir())
      restore_path = P.prepend_path(opener)
      server = device_provider(function()
        return P.json_route(token)
      end)
      scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = device_config() })
    elseif grant == "Client Credentials" then
      server = P.provider {
        ["POST /token"] = P.json_route(token),
        ["GET /api"] = { status = 200, body = "api ok" },
      }
      scratch = P.open_request(P.bearer_lines(server.url("/api")), {
        config = {
          ["Grant Type"] = grant,
          ["Client ID"] = "client-1",
          ["Client Secret"] = "s3cret",
          ["Token URL"] = server.url("/token"),
        },
      })
    else
      server = P.provider {
        ["POST /token"] = P.json_route(token),
        ["GET /api"] = { status = 200, body = "api ok" },
      }
      scratch = P.open_request(P.bearer_lines(server.url("/api")), {
        config = {
          ["Grant Type"] = grant,
          ["Client ID"] = "client-1",
          ["Client Secret"] = "s3cret",
          ["Token URL"] = server.url("/token"),
          Username = "alice",
          Password = "s3cret",
        },
      })
    end

    P.run_current()
    P.wait_saved_token(scratch)
    return P.read_json(scratch .. "/http-client.private.env.json").dev.Security.Auth["auth-id"].auth_data
  end

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A token without expires_in gets a lifetime of 10 seconds for every grant type
  local grants = { "Authorization Code", "Client Credentials", "Device Authorization", "Implicit", "Password" }
  for _, grant in ipairs(grants) do
    it("gives a token without expires_in a lifetime of 10 seconds for the " .. grant .. " grant", function()
      local saved = token_without_expiry(grant)

      assert.are.equal(10, saved.expires_in)
      assert.is_true(os.time() - saved.acquired_at <= 60)
    end)
  end

  -- @scenario specs/behaviours/proto-oauth-flows.feature: A token request after a Ctrl-C starts clean and gets its token
  it("gets the token in the next flow after a Ctrl-C ends the device poll", function()
    local opener = P.system_opener(P.new_dir())
    restore_path = P.prepend_path(opener)
    server = device_provider(function(n)
      if n == 1 then return { hang = true, status = 200, body = "" } end -- the first token request is never answered
      if n == 2 then return P.json_route({ error = "authorization_pending" }, 400) end
      return P.json_route { access_token = "dev-token-1", expires_in = 3600 }
    end)
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = device_config() })
    local mark = P.mark()

    require("kulala").run()
    helper.wait_for("the token request of the device poll", function()
      return count_path("/token") == 1
    end)
    vim.api.nvim_feedkeys(vim.keycode("<C-c>"), "mx", false)
    P.wait_message("Cancelling token acquisition for config: auth-id", mark)
    helper.wait_for("the cancelled token request to end", function()
      return vim.fn.system { "pgrep", "-f", server.url("/token") } == ""
    end)

    P.run_current()

    P.wait_saved_token(scratch)
    local saved = P.read_json(scratch .. "/http-client.private.env.json").dev.Security.Auth["auth-id"].auth_data
    assert.are.equal("dev-token-1", saved.access_token)
    assert.are.equal("Bearer dev-token-1", P.find_request(server, "GET", "/api").headers.authorization)
  end)

  -- @scenario specs/behaviours/proto-oauth-flows.feature: Ctrl-C ends a device poll that is still waiting for the token server
  it("ends a device poll that waits for the token server when Ctrl-C is pressed", function()
    local opener = P.system_opener(P.new_dir())
    restore_path = P.prepend_path(opener)
    server = device_provider(function()
      return { hang = true, status = 200, body = "" } -- reads the request and never answers
    end)
    scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = device_config() })
    local mark = P.mark()

    require("kulala").run()
    helper.wait_for("the token request of the device poll", function()
      return count_path("/token") == 1
    end)
    vim.api.nvim_feedkeys(vim.keycode("<C-c>"), "mx", false)

    P.wait_message("Cancelling token acquisition for config: auth-id", mark)
    local shown = P.since(mark)
    assert.is_nil(shown:find("stack traceback", 1, true))
    assert.is_nil(shown:find("attempt to", 1, true))

    -- Ctrl-C kills the token request in flight, so no curl process is left to end.
    helper.wait_for("the cancelled token request to end", function()
      return vim.fn.system { "pgrep", "-f", server.url("/token") } == ""
    end)
  end)
end)
