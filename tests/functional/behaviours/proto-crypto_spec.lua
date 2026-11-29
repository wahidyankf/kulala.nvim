-- Integration binding for proto-crypto.feature (contract C13). The real openssl process signs, digests and draws the
-- random bytes; no network is used and the log is captured with the output double of the test helper.
---@diagnostic disable: undefined-field, redefined-local
local CONFIG = require("kulala.config")
local CRYPTO = require("kulala.cmd.crypto")

local h = require("test_helper")

-- Independent answers (Node's crypto module): the signature of header.payload under the key s3cret, under the key
-- a"b$c, and the SHA-256 challenge of abc123.
local SIGNING_INPUT = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJhbGljZSJ9"
local SIG_S3CRET = "iG4X-JVfvYJy3rzsCErGO9LGFikv8Egjz-G6NhqV50k"
local SIG_QUOTE = "a7PfLkriXLi6aP2DIDVjCSRx3NpWUU9n0IKqM4qz6Zc"
local CHALLENGE_ABC123 = "bKE9UspwyIPg8LsQHkJaiehiTeUdstI5JZOvaoQRgJA"

describe("crypto helpers for Lua request scripts, integration", function()
  local output, saved_options

  before_each(function()
    output = h.Output.stub()
    saved_options = CONFIG.options
    CONFIG.setup { debug = true }
  end)

  after_each(function()
    output.reset()
    CONFIG.options = saved_options
  end)

  local function printed(fragment)
    return vim.iter(output.log):any(function(line)
      return tostring(line):find(fragment, 1, true) ~= nil
    end)
  end

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets a signed JWT with three parts separated by dots
  it("signs with the real openssl, giving three dot-separated parts", function()
    local token = CRYPTO.jwt_encode({ alg = "HS256", typ = "JWT" }, { sub = "alice" }, "s3cret")

    local parts = vim.split(token, ".", { plain = true })
    assert.are.equal(3, #parts)
    assert.are.equal(SIGNING_INPUT, parts[1] .. "." .. parts[2])
    assert.are.equal(SIG_S3CRET, parts[3])
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets a random URL-safe PKCE verifier each time
  it("gives two different 43-character URL-safe verifiers from the real random bytes", function()
    local first, second = CRYPTO.pkce_verifier(), CRYPTO.pkce_verifier()

    assert.are.equal(43, #first)
    assert.are.equal(43, #second)
    assert.is_truthy(first:match("^[%w_%-]+$"))
    assert.is_truthy(second:match("^[%w_%-]+$"))
    assert.are_not.equal(first, second)
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets the PKCE challenge for the chosen method
  it("returns the real openssl SHA-256 of the verifier, URL-safe Base64 encoded, for S256", function()
    assert.are.equal(CHALLENGE_ABC123, CRYPTO.pkce_challenge("abc123", "S256"))
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets the PKCE challenge for the chosen method
  it("returns the verifier itself for Plain", function()
    assert.are.equal("abc123", CRYPTO.pkce_challenge("abc123", "Plain"))
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A missing openssl is reported as an openssl failure, not a read error
  it("logs that openssl failed when the openssl command cannot be run", function()
    CONFIG.set { openssl_path = vim.fn.tempname() .. "/no-such-openssl-proto-crypto" }

    assert.is_nil(CRYPTO.pkce_verifier())
    assert.is_true(printed("openssl"))
    assert.is_false(printed("read random bytes"))
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: An HS256 key with quotes and dollar signs still gives the correct signature
  it("signs with the real openssl under a key that holds quotes and dollar signs", function()
    local token = CRYPTO.jwt_encode({ alg = "HS256", typ = "JWT" }, { sub = "alice" }, 'a"b$c')

    assert.is_string(token)
    assert.are.equal(SIG_QUOTE, token:match("%.([^.]+)$"))
  end)
end)
