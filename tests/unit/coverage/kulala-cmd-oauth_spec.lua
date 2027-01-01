-- Unit coverage for lua/kulala/cmd/oauth.lua: the token branches that the behaviour specs do not reach. The token
-- endpoint is the curl double of tests/unit/behaviours/doubles.lua, the environment files are in memory, and the
-- browser is a stub of vim.ui.open. The public entry points run the request in the coroutine that the module needs.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Db = require("kulala.db")

local ENV_PATH = "/ws/http/http-client.env.json"
local PRIVATE_PATH = "/ws/http/http-client.private.env.json"
local DEVICE_URL = "https://auth.example.com/device"
local TOKEN_URL = "https://auth.example.com/token"

local Oauth

local function auth_config(overrides)
  local config = {
    Type = "OAuth2",
    ["Grant Type"] = "Password",
    ["Client ID"] = "client-id",
    ["Client Secret"] = "client-secret",
    ["Token URL"] = TOKEN_URL,
    Username = "alice",
    Password = "hunter2",
  }
  for key, value in pairs(overrides or {}) do
    config[key] = value
  end
  return config
end

-- Writes the configuration "auth-id" under the environment "dev", as the request reads it.
local function set_config(config)
  D.files[ENV_PATH] = vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = config } } } }
  D.files[PRIVATE_PATH] = vim.json.encode { dev = {} }
  vim.g.kulala_selected_env = "dev"
end

-- The stored auth data of "auth-id", as the private environment file holds it after a token is written.
local function stored_auth_data()
  local private = vim.json.decode(D.files[PRIVATE_PATH])
  return vim.tbl_get(private, "dev", "Security", "Auth", "auth-id", "auth_data") or {}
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

describe("OAuth token branches (unit)", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    CONFIG.get().initialized = true
    package.loaded["kulala.cmd.oauth"] = nil
    Oauth = require("kulala.cmd.oauth")

    local buf = vim.api.nvim_create_buf(false, true)
    D.bufs[#D.bufs + 1] = buf
    vim.api.nvim_set_current_buf(buf)
    Db.set_current_buffer(buf)
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
    package.loaded["kulala.cmd.oauth"] = nil
  end)

  it("reports the error that the token endpoint returns, with its description", function()
    set_config(auth_config())
    D.replies[TOKEN_URL] = { stats = '{"error":"invalid_client","error_description":"bad secret"}' }

    Oauth.acquire_token_manually("auth-id")
    assert.is_true(
      vim.wait(5000, function()
        return #messages_with("Failed to") > 0
      end, 10),
      "no failure message was shown"
    )

    assert.is_true(#messages_with("invalid_client") > 0, vim.inspect(D.messages))
  end)

  it("reports that the token could not be acquired when the request fails", function()
    set_config(auth_config())
    D.replies[TOKEN_URL] = { stats = '{"error":"invalid_client"}' }

    Oauth.acquire_token_manually("auth-id")
    assert.is_true(
      vim.wait(5000, function()
        return #messages_with("Failed to acquire token for config: auth-id") > 0
      end, 10),
      "no token failure message was shown"
    )

    assert.is_true(#messages_with("Failed to acquire token for config: auth-id") > 0, vim.inspect(D.messages))
  end)

  it("stores the refresh token and the time it was acquired with the access token of a code exchange", function()
    set_config(auth_config {
      ["Grant Type"] = "Authorization Code",
      ["Auth URL"] = "https://auth.example.com/authorize",
      ["Redirect URL"] = "https://app.example.com/callback",
    })
    stub(vim.ui, "open", true)
    D.answers["Copy the code from the redirect URL and paste it here: "] = "code-1"
    D.replies[TOKEN_URL] = {
      stats = '{"access_token":"token-1","refresh_token":"refresh-1","expires_in":3600}',
    }

    Oauth.acquire_token_manually("auth-id")
    assert.is_true(
      vim.wait(5000, function()
        return stored_auth_data().access_token ~= nil
      end, 10),
      "the token was not stored"
    )

    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_true(body:find("code=code-1", 1, true) ~= nil, body)
    assert.is_same("token-1", stored_auth_data().access_token)
    assert.is_same("refresh-1", stored_auth_data().refresh_token)
    assert.is_same(D.now, stored_auth_data().refresh_token_acquired_at)
  end)

  it("sends the client id and the client secret URL-encoded in the code exchange", function()
    set_config(auth_config {
      ["Client ID"] = "client id",
      ["Client Secret"] = "s&cret",
      ["Client Credentials"] = "in body",
      ["Grant Type"] = "Authorization Code",
      ["Auth URL"] = "https://auth.example.com/authorize",
      ["Redirect URL"] = "https://app.example.com/callback",
    })
    stub(vim.ui, "open", true)
    D.answers["Copy the code from the redirect URL and paste it here: "] = "code-1"
    D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1"}' }

    Oauth.acquire_token_manually("auth-id")
    assert.is_true(
      vim.wait(5000, function()
        return stored_auth_data().access_token ~= nil
      end, 10),
      "the code exchange did not store a token"
    )

    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_truthy(body:find("client_id=client%20id", 1, true), body)
    assert.is_truthy(body:find("client_secret=s%26cret", 1, true), body)
  end)

  it("sends the client id URL-encoded in the device code request", function()
    set_config(auth_config {
      ["Client ID"] = "client id",
      ["Grant Type"] = "Device Authorization",
      ["Device Auth URL"] = DEVICE_URL,
    })
    D.replies[DEVICE_URL] = {
      stats = '{"device_code":"device-1","user_code":"USER-1",'
        .. '"verification_url":"https://auth.example.com/device","interval":0,"expires_in":600}',
    }
    D.replies[TOKEN_URL] = { stats = '{"access_token":"token-1","expires_in":3600}' }
    stub(vim.ui, "open", true)

    Oauth.acquire_token_manually("auth-id")
    assert.is_true(
      vim.wait(5000, function()
        return stored_auth_data().access_token ~= nil
      end, 10),
      "the token was not stored"
    )

    local body = arg_after(sent_to(DEVICE_URL), "-d")
    assert.is_truthy(body:find("client_id=client%20id", 1, true), body)
    assert.is_same("token-1", stored_auth_data().access_token)
  end)

  it("returns the stored token without asking for a new one when Acquire Automatically is false", function()
    set_config(auth_config { ["Acquire Automatically"] = false })
    D.files[PRIVATE_PATH] = vim.json.encode {
      dev = {
        Security = {
          Auth = {
            ["auth-id"] = {
              auth_data = { access_token = "stored-1", acquired_at = D.now, expires_in = 3600 },
            },
          },
        },
      },
    }

    local token = Oauth.get_token("accessToken", "auth-id")

    assert.is_same("stored-1", token)
    assert.is_same({}, D.sent)
  end)
end)
