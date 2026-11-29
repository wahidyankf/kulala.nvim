---@diagnostic disable: undefined-field, redefined-local
local CONFIG = require("kulala.config")
local Crypto = require("kulala.cmd.crypto")
local DB = require("kulala.db")
local Oauth = require("kulala.cmd.oauth")

local h = require("test_helper")

-- The real openssl process computes the digest, and the real env files supply the OAuth configuration.
local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

local function write_json(path, value)
  write_lines(path, { vim.json.encode(value) })
end

describe("HTTP OAuth PKCE and JWT signing, integration", function()
  local output, dir, saved_options

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", debug = true }
    dir = vim.fn.tempname() .. "-oauth"
    vim.fn.mkdir(dir .. "/api", "p")
  end)

  after_each(function()
    h.delete_all_bufs()
    output.reset()
    CONFIG.options = saved_options
    DB.set_current_buffer()
    vim.fn.delete(dir, "rf")
  end)

  local function use_auth_config(config)
    write_json(dir .. "/http-client.env.json", { dev = { Security = { Auth = { GAPI = config } } } })
    write_json(dir .. "/http-client.private.env.json", { dev = {} })
    write_lines(dir .. "/api/test.http", { "GET https://api.example.com/token" })
    h.create_buf({ "GET https://api.example.com/token" }, dir .. "/api/test.http")
    DB.set_current_buffer()
  end

  local function printed(fragment)
    return vim.iter(output.log):any(function(line)
      return tostring(line):find(fragment, 1, true) ~= nil
    end)
  end

  -- @scenario specs/behaviours/http-oauth-crypto.feature: PKCE challenge uses S256 by default and plain returns the verifier unchanged
  it("the default challenge is the base64url SHA-256 hash of the verifier, computed by openssl", function()
    -- the expected value is the SHA-256 of test-verifier, base64url encoded without padding
    assert.equal("JBbiqONGWPaAmwXk_8bT6UnlPfrn65D32eZlJS-zGG0", Crypto.pkce_challenge("test-verifier", nil))
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: PKCE challenge uses S256 by default and plain returns the verifier unchanged
  it("the challenge is the verifier unchanged when the method is plain", function()
    assert.equal("test-verifier", Crypto.pkce_challenge("test-verifier", "plain"))
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: An unsupported PKCE method or JWT algorithm logs an error
  it("an unsupported PKCE code challenge method logs an error when the OAuth request is built", function()
    use_auth_config {
      ["Grant Type"] = "Authorization Code",
      ["Client ID"] = "client",
      ["Redirect URL"] = "http://localhost:80/callback",
      ["Auth URL"] = "https://auth.example/authorize",
      ["Client Credentials"] = "none",
      PKCE = { ["Code Verifier"] = "verifier", ["Code Challenge Method"] = "XYZ" },
    }
    -- the browser cannot be opened here, so the request stops after the PKCE step
    stub(vim.ui, "open", function()
      return nil, "no browser"
    end)

    Oauth.acquire_auth("GAPI")
    vim.ui.open:revert()

    assert.is_true(printed("Unsupported PKCE method: XYZ"))
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: An unsupported PKCE method or JWT algorithm logs an error
  it("an unsupported JWT algorithm logs an error when the JWT for the request is built", function()
    use_auth_config {
      ["Grant Type"] = "Client Credentials",
      JWT = { header = { alg = "ES999" }, payload = { iss = "svc", iat = 1000, exp = 1050 } },
      ["Client Secret"] = "secret",
    }

    assert.is_nil(Oauth.create_JWT("GAPI"))
    assert.is_true(printed("Unsupported Algorithm: ES999"))
  end)
end)
