local Crypto = require("kulala.cmd.crypto")
local Env = require("kulala.parser.env")
local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")
local Oauth = require("kulala.cmd.oauth")
local Shell = require("kulala.cmd.shell_utils")
-- Loaded before any test runs: the first load reads the module source, which the hermetic helper refuses during a test.
require("kulala.parser.string_variables_parser")

-- The process and temp-file calls of openssl, and the file reads and writes around them, are doubled. The double
-- stands in for openssl: it digests the input file, or signs it, into the output file the production code reads back.
local files, logged, counter

local function openssl_doubles(digest)
  counter = 0
  stub(Crypto.boundary, "tmpname", function()
    counter = counter + 1
    return "/unit/tmp/http-oauth-crypto-" .. counter
  end)
  stub(Crypto.boundary, "remove", function() end)
  stub(Fs, "write_file", function(path, content)
    files[path] = content
    return true
  end)
  stub(Fs, "read_file", function(path)
    return files[path]
  end)
  stub(Crypto.boundary, "execute", function(cmd)
    -- "<openssl> dgst -sha256 ... -out <output> <input>", or the same with "-sign <key>" for a signature
    local output, input = cmd:match("%-out (%S+) (%S+)$")
    files[output] = digest(files[input])
    return true
  end)
end

local function error_messages()
  return vim.tbl_map(
    ---@param entry kulala.test.Notice
    function(entry)
      return entry.message
    end,
    vim
      .iter(logged)
      ---@param entry kulala.test.Notice
      :filter(function(entry)
        return entry.level == vim.log.levels.ERROR
      end)
      :totable()
  )
end

local function has_error(fragment)
  ---@param message string
  return vim.iter(error_messages()):any(function(message)
    return message:find(fragment, 1, true) ~= nil
  end)
end

-- Decodes the first segment of a compact JWT: base64url without padding, then JSON.
local function jwt_header(token)
  local segment = token:match("^([^.]+)%.")
  local standard = segment:gsub("-", "+"):gsub("_", "/")
  standard = standard .. string.rep("=", (4 - #standard % 4) % 4)
  return vim.json.decode(vim.base64.decode(standard))
end

describe("HTTP OAuth PKCE and JWT signing", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    files, logged = {}, {}
    stub(Logger, "log", function(message, level)
      table.insert(logged, { message = message, level = level })
    end)
    stub(Logger, "debug", function() end) -- reads the monotonic clock before it checks the level
  end)

  after_each(function()
    snapshot:revert()
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: PKCE challenge uses S256 by default and plain returns the verifier unchanged
  it("the challenge is the base64url SHA-256 hash of the verifier when no method is set", function()
    openssl_doubles(function(input)
      -- a fixed digest for the one verifier the double accepts; the bytes need base64url escaping
      assert(input == "test-verifier", "openssl was given " .. tostring(input))
      return "\251\255\191"
    end)

    assert.equal("-_-_", Crypto.pkce_challenge("test-verifier", nil))
    assert.is_false(has_error("Unsupported"))
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: PKCE challenge uses S256 by default and plain returns the verifier unchanged
  it("the challenge is the verifier unchanged when the method is plain", function()
    local challenge = Crypto.pkce_challenge("test-verifier", "plain")

    assert.equal("test-verifier", challenge)
    assert.is_false(has_error("Unsupported"))
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: An unsupported PKCE method or JWT algorithm logs an error
  it("an unsupported PKCE code challenge method logs an error when the OAuth request is built", function()
    stub(Env, "get_env", function()
      return {
        Security = {
          Auth = {
            gapi = {
              ["Grant Type"] = "Authorization Code",
              ["Client ID"] = "client",
              ["Redirect URL"] = "http://localhost:80/callback",
              ["Auth URL"] = "https://auth.example/authorize",
              ["Client Credentials"] = "none",
              ["Browser CMD"] = "/usr/bin/fake-browser",
              PKCE = { ["Code Verifier"] = "verifier", ["Code Challenge Method"] = "XYZ" },
            },
          },
        },
      }
    end)
    stub(Env, "update_http_client_auth", function() end)
    -- no browser can be started in a unit test, so the request stops after the PKCE step
    stub(Shell, "run", function()
      return nil, "no browser"
    end)

    Oauth.acquire_auth("gapi")

    assert.is_true(has_error("Unsupported PKCE method: XYZ"))
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: An unsupported PKCE method or JWT algorithm logs an error
  it("an unsupported JWT algorithm logs an error when the JWT for the request is built", function()
    stub(Env, "get_env", function()
      return {
        Security = {
          Auth = {
            gapi = {
              ["Grant Type"] = "Client Credentials",
              JWT = { header = { alg = "ES999" }, payload = { iss = "svc", iat = 1000, exp = 1050 } },
              ["Client Secret"] = "secret",
            },
          },
        },
      }
    end)

    assert.is_nil(Oauth.create_JWT("gapi"))
    assert.is_true(has_error("Unsupported Algorithm: ES999"))
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: JWT is signed with HS256 or RS256
  it("a JWT signed with HS256 names HS256 in its header", function()
    openssl_doubles(function()
      return "signature"
    end)

    local token = Crypto.jwt_encode({ alg = "HS256", typ = "JWT" }, { iss = "svc", iat = 1000, exp = 1050 }, "secret")

    assert.is_string(token)
    assert.same({ alg = "HS256", typ = "JWT" }, jwt_header(token))
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: JWT is signed with HS256 or RS256
  it("a JWT signed with RS256 names RS256 in its header", function()
    openssl_doubles(function()
      return "signature"
    end)

    local token = Crypto.jwt_encode({ alg = "RS256", typ = "JWT" }, { iss = "svc", iat = 1000, exp = 1050 }, "key")

    assert.is_string(token)
    assert.same({ alg = "RS256", typ = "JWT" }, jwt_header(token))
  end)
end)
