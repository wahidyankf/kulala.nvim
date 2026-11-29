-- End-to-end examples for proto-oauth-tokens.feature. A request sends a token from an OAuth configuration. A loopback
-- provider answers the token endpoints, and a test asserts the Authorization header the provider received, or the log.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

---Decodes a base64url segment of a JWT.
local function unb64url(segment)
  local std = segment:gsub("-", "+"):gsub("_", "/")
  return vim.base64.decode(std .. string.rep("=", (4 - #std % 4) % 4))
end

---Whether the saved token is still valid: acquired now, for an hour.
local function fresh_token(access_token, extra)
  return vim.tbl_extend(
    "force",
    { access_token = access_token, expires_in = 3600, acquired_at = os.time() },
    extra or {}
  )
end

describe("end-to-end: OAuth access tokens for requests", function()
  local server, scratch, restore_path

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    P.restore_prints()
    if restore_path then restore_path() end
    server, scratch, restore_path = nil, nil, nil
  end)

  ---A provider with a token endpoint that answers the given token, and an API that answers any request.
  local function provider(token)
    return P.provider {
      ["POST /token"] = P.json_route(token or { access_token = "access-1", expires_in = 3600 }),
      ["GET /api"] = { status = 200, body = "api ok" },
    }
  end

  ---The requests the provider received on a path.
  local function requests_to(path)
    local found = {}
    for _, request in ipairs(server.requests) do
      if request.path == path then found[#found + 1] = request end
    end
    return found
  end

  local function api_bearer()
    return server.requests[#server.requests].headers.authorization
  end

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The token variable sends the stored token or a newly acquired one
  it("sends the stored token when a valid access token is saved", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Token URL"] = server.url("/token"),
      },
      auth_data = fresh_token("stored-1"),
    })

    P.run_current()

    assert.are.equal("Bearer stored-1", api_bearer())
    assert.are.equal(0, #requests_to("/token"))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The token variable sends the stored token or a newly acquired one
  it("acquires a token and sends it when no token is saved", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Token URL"] = server.url("/token"),
      },
    })

    P.run_current()

    assert.are.equal("Bearer access-1", api_bearer())
    assert.are.equal(1, #requests_to("/token"))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The ID token is sent when the ID token variable or setting is used
  it("sends the ID token when the idToken variable is used", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api"), '{{$auth.idToken("auth-id")}}'), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Token URL"] = server.url("/token"),
      },
      auth_data = fresh_token("access-1", { id_token = "id-1" }),
    })

    P.run_current()

    assert.are.equal("Bearer id-1", api_bearer())
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The ID token is sent when the ID token variable or setting is used
  it("sends the ID token when the token variable has Use ID Token set", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Token URL"] = server.url("/token"),
        ["Use ID Token"] = true,
      },
      auth_data = fresh_token("access-1", { id_token = "id-1" }),
    })

    P.run_current()

    assert.are.equal("Bearer id-1", api_bearer())
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: An expired access token is refreshed before the request is sent
  it("refreshes an expired access token before the request is sent", function()
    server = provider { access_token = "refreshed-1", expires_in = 3600 }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Token URL"] = server.url("/token"),
      },
      auth_data = {
        access_token = "old-1",
        refresh_token = "refresh-1",
        acquired_at = os.time() - 600,
        expires_in = 300,
        refresh_token_acquired_at = os.time(),
        refresh_token_expires_in = 1800,
      },
    })

    P.run_current()

    local refresh = P.form(requests_to("/token")[1].body)
    assert.are.equal("refresh_token", refresh.grant_type)
    assert.are.equal("refresh-1", refresh.refresh_token)
    assert.are.equal("Bearer refreshed-1", api_bearer())
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: Acquire Automatically false sends a stored token and asks for no new token
  it("sends the stored token and asks for no new token when Acquire Automatically is false", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Token URL"] = server.url("/token"),
        ["Acquire Automatically"] = false,
      },
      auth_data = fresh_token("stored-1"),
    })

    P.run_current()

    assert.are.equal("Bearer stored-1", api_bearer())
    assert.are.equal(0, #requests_to("/token"))
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: A token variable with an unknown configuration name logs an error
  it("logs an error when the token variable names no configuration", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api"), '{{$auth.token("missing-id")}}'))

    local mark = P.mark()
    require("kulala").run()
    P.wait_message("Auth config key not found.", mark)
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: A missing required field is named with its configuration id in the log
  it("names the missing Token URL and the configuration id in the log", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = { ["Grant Type"] = "Client Credentials", ["Client ID"] = "client-1", ["Client Secret"] = "s3cret" },
    })

    local mark = P.mark()
    require("kulala").run()
    P.wait_message("Missing required field [Token URL] in the Auth config: auth-id", mark)
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The password grant exchanges the username and password for a token
  it("exchanges the username and the password for a token", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Password",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        Username = "alice",
        Password = "s3cret",
        ["Token URL"] = server.url("/token"),
      },
    })

    P.run_current()

    local form = P.form(requests_to("/token")[1].body)
    assert.are.equal("password", form.grant_type)
    assert.are.equal("alice", form.username)
    assert.are.equal("s3cret", form.password)
    assert.are.equal("Bearer access-1", api_bearer())
  end)

  for _, row in ipairs {
    { method = "basic", check = "the Basic authorization header" },
    { method = "in body", check = "the client secret in the body" },
    { method = "none", check = "no client secret" },
  } do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: The Password grant sends the client secret as configured
    it("Password grant with the method " .. row.method .. " sends " .. row.check, function()
      server = provider()
      scratch = P.open_request(P.bearer_lines(server.url("/api")), {
        config = {
          ["Grant Type"] = "Password",
          ["Client ID"] = "client-1",
          ["Client Secret"] = "s3cret",
          ["Client Credentials"] = row.method,
          Username = "alice",
          Password = "hunter2",
          ["Token URL"] = server.url("/token"),
        },
      })

      P.run_current()

      local token_request = requests_to("/token")[1]
      local form = P.form(token_request.body)
      local basic = token_request.headers.authorization
      if row.method == "basic" then
        assert.are.equal("Basic " .. vim.base64.encode("client-1:s3cret"), basic)
        assert.is_nil(form.client_secret)
      elseif row.method == "in body" then
        assert.is_nil(basic)
        assert.are.equal("s3cret", form.client_secret)
      else
        assert.is_nil(basic)
        assert.is_nil(form.client_secret)
      end
    end)
  end

  for _, row in ipairs {
    { method = "basic", check = "the Basic authorization header" },
    { method = "in body", check = "the client secret in the body" },
    { method = "none", check = "no client secret" },
  } do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: Client Credentials sends the client secret as configured
    it("Client Credentials with the method " .. row.method .. " sends " .. row.check, function()
      server = provider()
      scratch = P.open_request(P.bearer_lines(server.url("/api")), {
        config = {
          ["Grant Type"] = "Client Credentials",
          ["Client ID"] = "client-1",
          ["Client Secret"] = "s3cret",
          ["Client Credentials"] = row.method,
          ["Token URL"] = server.url("/token"),
        },
      })

      P.run_current()

      local token_request = requests_to("/token")[1]
      local form = P.form(token_request.body)
      local basic = token_request.headers.authorization
      if row.method == "basic" then
        assert.are.equal("Basic " .. vim.base64.encode("client-1:s3cret"), basic)
        assert.is_nil(form.client_secret)
      elseif row.method == "in body" then
        assert.is_nil(basic)
        assert.are.equal("s3cret", form.client_secret)
      else
        assert.is_nil(basic)
        assert.is_nil(form.client_secret)
      end
    end)
  end

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The jwt method sends a signed JWT unless an Assertion is set
  it("sends a JWT signed with the Client Secret when no Assertion is set", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Client Credentials"] = "jwt",
        ["Token URL"] = server.url("/token"),
        JWT = { header = { alg = "HS256" }, payload = { sub = "client-1" } },
      },
    })

    P.run_current()

    local assertion = P.form(requests_to("/token")[1].body).assertion
    local header, payload, signature = assertion:match("^([^.]+)%.([^.]+)%.([^.]+)$")
    assert.is_not_nil(header, "the assertion is not a three part JWT")
    assert.are.equal("HS256", vim.json.decode(unb64url(header)).alg)
    assert.are.equal("client-1", vim.json.decode(unb64url(payload)).sub)
    assert.are.equal(P.base64url(P.hmac_sha256("s3cret", header .. "." .. payload)), signature)
  end)

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The jwt method sends a signed JWT unless an Assertion is set
  it("sends the Assertion in place of a new JWT when one is set", function()
    server = provider()
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Client Credentials"] = "jwt",
        ["Token URL"] = server.url("/token"),
        Assertion = "my-assertion",
        JWT = { header = { alg = "HS256" }, payload = { sub = "client-1" } },
      },
    })

    P.run_current()

    assert.are.equal("my-assertion", P.form(requests_to("/token")[1].body).assertion)
  end)

  for _, row in ipairs {
    { alg = "RS256", key = "private_key", message = "RS256 key not found for config auth-id" },
    { alg = "HS256", key = "Client Secret", message = "HS256 key not found for config auth-id" },
  } do
    -- @scenario specs/behaviours/proto-oauth-tokens.feature: A JWT without its signing key logs a key not found message
    it("logs that the " .. row.alg .. " key is not found when no " .. row.key .. " is set", function()
      server = provider()
      local config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Credentials"] = "jwt",
        ["Token URL"] = server.url("/token"),
        JWT = { header = { alg = row.alg }, payload = { sub = "client-1" } },
      }
      if row.key == "Client Secret" then config["Client Secret"] = nil end
      scratch = P.open_request(P.bearer_lines(server.url("/api")), { config = config })

      local mark = P.mark()
      require("kulala").run()
      P.wait_message(row.message, mark)
    end)
  end

  -- @scenario specs/behaviours/proto-oauth-tokens.feature: The implicit grant returns the access token from the redirect
  it("returns the access token that the browser was redirected with", function()
    local port = P.free_port()
    local redirect = "http://localhost:" .. port .. "/callback"
    server = provider()
    local browser = P.browser(P.new_dir(), {
      'curl -s --retry 10 --retry-connrefused --retry-delay 0 "'
        .. redirect
        .. '?access_token=implicit-1" -o /dev/null',
    })
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Implicit",
        ["Client ID"] = "client-1",
        ["Auth URL"] = server.url("/authorize"),
        ["Redirect URL"] = redirect,
        ["Browser CMD"] = browser,
      },
    })

    P.run_current()

    assert.are.equal("Bearer implicit-1", api_bearer())
  end)
end)
