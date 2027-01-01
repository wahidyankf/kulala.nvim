-- Integration binding for proto-oauth-token-requests.feature: the token request goes through the real request code,
-- the real environment files and a real buffer; only the curl process is stubbed.
local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Oauth = require("kulala.cmd.oauth")
local h = require("test_helper")
local replace = require("test_helper.replace").replace

-- The editor's print, from the test helper: the Logger writes through vim.print.
local real_print = h.real_print

local TOKEN_URL = "https://auth.example.com/token"
local REVOKE_URL = "https://auth.example.com/revoke"
local API_URL = "https://api.example.com/data"

local function write_file(path, content)
  local file = assert(io.open(path, "w"))
  file:write(content)
  file:close()
end

local function shown()
  return vim.api.nvim_exec2("messages", { output = true }).output
end

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd or {}) do
    if arg == flag then return cmd[i + 1] end
  end
end

describe("OAuth token request options and failures (integration)", function()
  local dir, sent, replies, real_system, saved_options

  -- Writes the environment and the private file for "auth-id", and a buffer with a request that uses the token.
  local function set_config(config, auth_data)
    write_file(
      dir .. "/" .. "http-client.env.json",
      vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = config } } } }
    )
    write_file(
      dir .. "/" .. "http-client.private.env.json",
      vim.json.encode {
        dev = { Security = { Auth = { ["auth-id"] = { auth_data = auth_data or {} } } } },
      }
    )
    write_file(dir .. "/main.http", "GET " .. API_URL .. "\n")
    DB.set_current_buffer(
      h.create_buf({ "GET " .. API_URL, 'Authorization: Bearer {{$auth.token("auth-id")}}' }, dir .. "/main.http")
    )
    vim.g.kulala_selected_env = "dev"
  end

  local function curl_stub()
    replace(vim, "system", function(cmd, _, on_exit)
      table.insert(sent, cmd)
      local reply = replies[cmd[#cmd]] or {}
      if on_exit then
        on_exit { code = reply.code or 0, signal = 0, stdout = reply.stdout or '{ "response_code": 200 }', stderr = "" }
      end
      return {
        wait = function()
          return {}
        end,
        kill = function() end,
        is_closing = function()
          return false
        end,
      }
    end)
  end

  local function run_request()
    CMD.run_parser(nil, 0, function() end)
  end

  local function sent_to(url)
    return vim.iter(sent):find(function(cmd)
      return cmd[#cmd] == url
    end)
  end

  local function wait_for_sent(url)
    return vim.wait(3000, function()
      return vim.iter(sent):any(function(cmd)
        return cmd[#cmd] == url
      end)
    end, 10)
  end

  before_each(function()
    vim.print = real_print
    CMD.queue:reset()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    sent, replies = {}, {}
    real_system = vim.system
    saved_options = vim.deepcopy(CONFIG.options.additional_curl_options or {})
    DB.data, DB.current_buffer = nil, nil
    vim.cmd("messages clear")
    curl_stub()
  end)

  after_each(function()
    CMD.queue:reset()
    vim.system = real_system
    CONFIG.options.additional_curl_options = saved_options
    h.delete_all_bufs()
    DB.data, DB.current_buffer = nil, nil
    vim.g.kulala_selected_env = nil
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: additional_curl_options also apply to OAuth requests
  it("sends the additional curl options with the token request", function()
    CONFIG.options.additional_curl_options = { "--insecure" }
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Client Credentials",
      ["Client ID"] = "client-id",
      ["Client Secret"] = "client-secret",
      ["Token URL"] = TOKEN_URL,
    }
    replies[TOKEN_URL] = { stdout = '{"access_token":"token-1","expires_in":3600}' }

    run_request()
    assert.is_true(wait_for_sent(API_URL), shown())

    assert.is_true(vim.tbl_contains(sent_to(TOKEN_URL), "--insecure"))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: A failed token request reports one failure and no timeout 30 seconds later
  it("reports the failed token request once and no timeout in the seconds after", function()
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Client Credentials",
      ["Client ID"] = "client-id",
      ["Client Secret"] = "client-secret",
      ["Token URL"] = TOKEN_URL,
    }
    replies[TOKEN_URL] = { code = 7 }

    run_request()
    assert.is_true(
      vim.wait(3000, function()
        return shown():find("Request failed", 1, true) ~= nil
      end, 10),
      shown()
    )
    vim.wait(1000)

    local out = shown()
    local _, failures = out:gsub("Request failed", "")
    assert.equal(1, failures, out)
    assert.is_nil(out:find("Request timeout", 1, true), out)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: A failed token request does not log the password or the client secret
  it("does not log the password or the client secret when the token request fails", function()
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Password",
      ["Client ID"] = "client-id",
      ["Client Secret"] = "s3cret",
      Username = "alice",
      Password = "hunter2",
      ["Token URL"] = TOKEN_URL,
    }
    replies[TOKEN_URL] = { code = 7 }

    run_request()
    assert.is_true(
      vim.wait(3000, function()
        return shown():find("Request failed", 1, true) ~= nil
      end, 10),
      shown()
    )

    local out = shown()
    assert.is_nil(out:find("s3cret", 1, true), out)
    assert.is_nil(out:find("hunter2", 1, true), out)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Client ID and client secret are URL encoded in the token request body
  it("sends the client ID and client secret percent-encoded in the token request body", function()
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Client Credentials",
      ["Client Credentials"] = "in body",
      ["Client ID"] = "id&x",
      ["Client Secret"] = "a&b=c",
      ["Token URL"] = TOKEN_URL,
    }
    replies[TOKEN_URL] = { stdout = '{"access_token":"token-1","expires_in":3600}' }

    run_request()
    assert.is_true(wait_for_sent(API_URL), shown())

    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_not_nil(body:find("client_id=id%26x", 1, true), body)
    assert.is_not_nil(body:find("client_secret=a%26b%3Dc", 1, true), body)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Revoking without a Client Secret key shows a message, not a Lua error
  it("revokes without a Client Secret key and reports the outcome", function()
    set_config({
      Type = "OAuth2",
      ["Grant Type"] = "Client Credentials",
      ["Client ID"] = "client-id",
      ["Revoke URL"] = REVOKE_URL,
    }, { access_token = "access-1" })
    replies[REVOKE_URL] = { stdout = "{}" }

    assert.has_no.errors(function()
      Oauth.revoke_token("auth-id")
    end)
    assert.is_true(
      vim.wait(3000, function()
        return shown():find("Token revoked for config: auth-id", 1, true) ~= nil
      end, 10),
      shown()
    )

    assert.is_nil(shown():find("attempt to", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: A failed token request does not log the password or the client secret
  it("keeps the password, the client secret and the token out of the debug log of a successful request", function()
    CONFIG.set { debug = true }
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Password",
      ["Client ID"] = "client-id",
      ["Client Secret"] = "s3cret",
      Username = "alice",
      Password = "hunter2",
      ["Token URL"] = TOKEN_URL,
    }
    replies[TOKEN_URL] = { stdout = '{"access_token":"tok-9","expires_in":3600}' }

    run_request()
    assert.is_true(wait_for_sent(API_URL), shown())

    local out = shown()
    assert.is_truthy(out:find("Payload:", 1, true), out) -- the debug log is on
    assert.is_nil(out:find("s3cret", 1, true), out)
    assert.is_nil(out:find("hunter2", 1, true), out)
    assert.is_nil(out:find("tok-9", 1, true), out)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Client ID and client secret are URL encoded in the token request body
  it("percent-encodes the client ID and client secret in the password grant body", function()
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Password",
      ["Client Credentials"] = "in body",
      ["Client ID"] = "id&x",
      ["Client Secret"] = "a&b=c",
      Username = "alice",
      Password = "s3cret",
      ["Token URL"] = TOKEN_URL,
    }
    replies[TOKEN_URL] = { stdout = '{"access_token":"password-token","expires_in":3600}' }

    run_request()
    assert.is_true(wait_for_sent(API_URL), shown())

    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_not_nil(body:find("client_id=id%26x", 1, true), body)
    assert.is_not_nil(body:find("client_secret=a%26b%3Dc", 1, true), body)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Username and password are form encoded in the password grant token request body
  it("form encodes the username and the password in the password grant body", function()
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Password",
      ["Client ID"] = "client-id",
      ["Client Secret"] = "client-secret",
      Username = "user@example.com",
      Password = "p&ss w+rd=%",
      ["Token URL"] = TOKEN_URL,
    }
    replies[TOKEN_URL] = { stdout = '{"access_token":"password-token","expires_in":3600}' }

    run_request()
    assert.is_true(wait_for_sent(API_URL), shown())

    assert.equal(
      "client_id=client-id&username=user%40example.com&password=p%26ss%20w%2Brd%3D%25&grant_type=password",
      arg_after(sent_to(TOKEN_URL), "-d")
    )
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Scope and custom request parameters are form encoded in the token request body
  it("form encodes the scope and a custom request parameter in the token request body", function()
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Password",
      ["Client ID"] = "client-id",
      ["Client Secret"] = "client-secret",
      Username = "alice",
      Password = "hunter2",
      Scope = "read & write",
      ["Custom Request Parameters"] = { audience = { Value = "https://api.example.com/?a=1", Use = "Everywhere" } },
      ["Token URL"] = TOKEN_URL,
    }
    replies[TOKEN_URL] = { stdout = '{"access_token":"password-token","expires_in":3600}' }

    run_request()
    assert.is_true(wait_for_sent(API_URL), shown())

    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_not_nil(body:find("&scope=read%20%26%20write", 1, true), body)
    assert.is_not_nil(body:find("&audience=https%3A%2F%2Fapi.example.com%2F%3Fa%3D1", 1, true), body)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Client ID and client secret are form encoded in the Basic authorization header
  it("form encodes the client ID and client secret in the Basic authorization header", function()
    set_config {
      Type = "OAuth2",
      ["Grant Type"] = "Client Credentials",
      ["Client ID"] = "id&x",
      ["Client Secret"] = "a&b=c",
      ["Token URL"] = TOKEN_URL,
    }
    replies[TOKEN_URL] = { stdout = '{"access_token":"token-1","expires_in":3600}' }

    run_request()
    assert.is_true(wait_for_sent(API_URL), shown())

    local expected = "Authorization: Basic " .. vim.base64.encode("id%26x:a%26b%3Dc")
    assert.is_true(vim.tbl_contains(sent_to(TOKEN_URL), expected), vim.inspect(sent_to(TOKEN_URL)))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Client ID and client secret are URL encoded in the token request body
  it("percent-encodes the client ID and client secret in the refresh request body", function()
    local now = os.time()
    set_config({
      Type = "OAuth2",
      ["Grant Type"] = "Client Credentials",
      ["Client Credentials"] = "in body",
      ["Client ID"] = "id&x",
      ["Client Secret"] = "a&b=c",
      ["Token URL"] = TOKEN_URL,
    }, { refresh_token = "refresh-1", refresh_token_acquired_at = now, refresh_token_expires_in = 3600 })
    replies[TOKEN_URL] = { stdout = '{"access_token":"refreshed-1","expires_in":3600}' }

    Oauth.refresh_token_manually("auth-id")

    assert.is_true(
      vim.wait(3000, function()
        return sent_to(TOKEN_URL) ~= nil
      end, 10),
      shown()
    )
    local body = arg_after(sent_to(TOKEN_URL), "-d")
    assert.is_not_nil(body:find("refresh_token=refresh-1", 1, true), body)
    assert.is_not_nil(body:find("client_id=id%26x", 1, true), body)
    assert.is_not_nil(body:find("client_secret=a%26b%3Dc", 1, true), body)
  end)
end)
