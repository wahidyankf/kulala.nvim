-- Unit binding for proto-oauth-token-requests.feature.
-- Hermetic: the token endpoint is the doubles' curl (tests/unit/behaviours/doubles.lua), the environment files are
-- in-memory, and the clock is fixed. A failed request is simulated by a curl exit code; the 30 second request timer is
-- a fake that the test fires by hand, so no test waits for real time.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Waits = require("unit.waits")

local ENV_PATH = "/ws/http/http-client.env.json"
local PRIVATE_PATH = "/ws/http/http-client.private.env.json"
local TOKEN_URL = "https://auth.example.com/token"
local REVOKE_URL = "https://auth.example.com/revoke"
local API_URL = "https://api.example.com/data"

local Oauth

local function auth_config(overrides)
  local config = {
    Type = "OAuth2",
    ["Grant Type"] = "Client Credentials",
    ["Client Credentials"] = "basic",
    ["Client ID"] = "client-id",
    ["Client Secret"] = "client-secret",
    ["Token URL"] = TOKEN_URL,
    ["Revoke URL"] = REVOKE_URL,
  }
  for key, value in pairs(overrides or {}) do
    config[key] = value
  end
  return config
end

-- Writes the environment that the request reads: the configuration "auth-id" under the environment "dev".
local function set_config(config)
  D.files[ENV_PATH] = vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = config } } } }
  D.files[PRIVATE_PATH] = vim.json.encode { dev = {} }
  vim.g.kulala_selected_env = "dev"
end

-- Runs a request that uses the token variable of "auth-id", so the token is acquired as a request would acquire it.
local function run_with_token()
  return D.run { "GET " .. API_URL, 'Authorization: Bearer {{$auth.token("auth-id")}}' }
end

local function sent_to(url)
  return vim.iter(D.sent):find(function(cmd)
    return cmd[#cmd] == url
  end)
end

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd or {}) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function messages_with(fragment)
  return vim
    .iter(D.messages)
    ---@param message string
    :filter(function(message)
      return message:find(fragment, 1, true) ~= nil
    end)
    :totable()
end

local function any_message_has(fragment)
  return #messages_with(fragment) > 0
end

-- The timers that the request code starts instead of the real loop: each one is kept so the test can fire it later.
local function fake_timers()
  local timers = {}
  stub(vim.uv, "new_timer", function()
    local timer = {}
    function timer.start(_, _, _, callback)
      timer.callback = callback
    end
    function timer.close() end
    function timer.is_closing()
      return false
    end
    table.insert(timers, timer)
    return timer
  end)
  return {
    fire_all = function()
      for _, timer in ipairs(timers) do
        if timer.callback then timer.callback() end
      end
    end,
  }
end

describe("OAuth token request options and failures (unit)", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    CONFIG.get().initialized = true
    package.loaded["kulala.cmd.oauth"] = nil
    Oauth = require("kulala.cmd.oauth")
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
    package.loaded["kulala.cmd.oauth"] = nil
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: additional_curl_options also apply to OAuth requests
  it("adds the additional curl options to the token request", function()
    CONFIG.options.additional_curl_options = { "--insecure" }
    set_config(auth_config())
    D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }

    run_with_token()

    assert.is_true(vim.tbl_contains(sent_to(TOKEN_URL), "--insecure"))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: A failed token request reports one failure and no timeout 30 seconds later
  it("reports the token request failure once and no timeout after 30 seconds", function()
    set_config(auth_config())
    D.replies[TOKEN_URL] = { code = 7 }
    local timers = fake_timers()

    run_with_token()
    Waits.until_true(function()
      return #messages_with("Request") > 0
    end, "the token request did not fail")
    Waits.drain()
    timers.fire_all()
    Waits.drain()

    assert.equal(1, #messages_with("Request"), vim.inspect(D.messages))
    assert.equal(0, #messages_with("timeout"), vim.inspect(D.messages))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: A failed token request does not log the password or the client secret
  it("logs the token request failure without the password or the client secret", function()
    set_config(auth_config {
      ["Grant Type"] = "Password",
      ["Client Secret"] = "s3cret",
      Username = "alice",
      Password = "hunter2",
    })
    D.replies[TOKEN_URL] = { code = 7 }
    fake_timers()

    run_with_token()
    Waits.until_true(function()
      return any_message_has("Request")
    end, "the token request did not fail")

    assert.is_true(any_message_has("Request"), vim.inspect(D.messages))
    assert.is_false(any_message_has("s3cret"), vim.inspect(D.messages))
    assert.is_false(any_message_has("hunter2"), vim.inspect(D.messages))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Client ID and client secret are URL encoded in the token request body
  it("sends the client ID and client secret percent-encoded in the token request body", function()
    set_config(auth_config {
      ["Client Credentials"] = "in body",
      ["Client ID"] = "id&x",
      ["Client Secret"] = "a&b=c",
    })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }

    run_with_token()

    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_true(body:find("client_id=id%26x", 1, true) ~= nil, body)
    assert.is_true(body:find("client_secret=a%26b%3Dc", 1, true) ~= nil, body)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Username and password are form encoded in the password grant token request body
  it("form encodes the username and the password in the password grant body", function()
    set_config(auth_config {
      ["Grant Type"] = "Password",
      Username = "user@example.com",
      Password = "p&ss w+rd=%",
    })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }

    run_with_token()

    assert.equal(
      "client_id=client-id&username=user%40example.com&password=p%26ss%20w%2Brd%3D%25&grant_type=password",
      arg_after(sent_to(TOKEN_URL), "-d")
    )
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Scope and custom request parameters are form encoded in the token request body
  it("form encodes the scope and a custom request parameter in the token request body", function()
    set_config(auth_config {
      ["Grant Type"] = "Password",
      Username = "alice",
      Password = "hunter2",
      Scope = "read & write",
      ["Custom Request Parameters"] = { audience = { Value = "https://api.example.com/?a=1", Use = "Everywhere" } },
    })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }

    run_with_token()

    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_true(body:find("&scope=read%20%26%20write", 1, true) ~= nil, body)
    assert.is_true(body:find("&audience=https%3A%2F%2Fapi.example.com%2F%3Fa%3D1", 1, true) ~= nil, body)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Client ID and client secret are form encoded in the Basic authorization header
  it("form encodes the client ID and client secret before the Basic authorization header is built", function()
    set_config(auth_config {
      ["Client ID"] = "id&x",
      ["Client Secret"] = "a&b=c",
    })
    D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }

    run_with_token()

    local expected = "Authorization: Basic " .. vim.base64.encode("id%26x:a%26b%3Dc")
    assert.is_true(vim.tbl_contains(sent_to(TOKEN_URL), expected), vim.inspect(sent_to(TOKEN_URL)))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Revoking without a Client Secret key shows a message, not a Lua error
  it("revokes without a Client Secret key and reports the outcome instead of a Lua error", function()
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Client Credentials",
      ["Client ID"] = "client-id",
      ["Token URL"] = TOKEN_URL,
      ["Revoke URL"] = REVOKE_URL,
    }
    D.files[PRIVATE_PATH] = vim.json.encode {
      dev = { Security = { Auth = { ["auth-id"] = { auth_data = { access_token = "access-1" } } } } },
    }
    D.replies[REVOKE_URL] = { stats = "{}" }

    assert.has_no.errors(function()
      Oauth.revoke_token("auth-id")
    end)
    Waits.until_true(function()
      return any_message_has("Token revoked for config: auth-id")
    end, "the token was not revoked")

    assert.is_true(any_message_has("Token revoked for config: auth-id"), vim.inspect(D.messages))
    assert.is_false(any_message_has("attempt to"), vim.inspect(D.messages))
  end)
end)
