-- End-to-end examples for proto-crypto.feature. The library functions run the real openssl binary, and each test checks
-- the value against an independent openssl computation or against the format the scenario states.
local Crypto = require("kulala.cmd.crypto")
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

describe("end-to-end: crypto helpers for Lua scripts", function()
  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.fresh_state {}
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets a signed JWT with three parts separated by dots
  it("signs a JWT with three dot-separated parts, the HMAC-SHA256 of the first two", function()
    local token = assert(Crypto.jwt_encode({ alg = "HS256", typ = "JWT" }, { sub = "alice" }, "s3cret"))

    local parts = vim.split(token, ".", { plain = true })
    assert.are.equal(3, #parts)
    assert.are.equal(P.base64url(P.hmac_sha256("s3cret", parts[1] .. "." .. parts[2])), parts[3])
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets a random URL-safe PKCE verifier each time
  it("gives a random 43-character URL-safe PKCE verifier each time", function()
    local first, second = assert(Crypto.pkce_verifier()), assert(Crypto.pkce_verifier())

    assert.are.equal(43, #first)
    assert.are.equal(43, #second)
    assert.is_truthy(first:match("^[A-Za-z0-9_%-]+$"))
    assert.is_truthy(second:match("^[A-Za-z0-9_%-]+$"))
    assert.are_not.equal(first, second)
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets the PKCE challenge for the chosen method
  it("gives the URL-safe Base64 of the SHA-256 hash of the verifier for S256", function()
    local challenge = Crypto.pkce_challenge("abc123", "S256")

    assert.are.equal(P.base64url(P.sha256("abc123")), challenge)
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets the PKCE challenge for the chosen method
  it("gives the verifier itself for the Plain method", function()
    assert.are.equal("abc123", Crypto.pkce_challenge("abc123", "Plain"))
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A missing openssl is reported as an openssl failure, not a read error
  it("names openssl as the failed command when openssl cannot be run", function()
    local dir = P.new_dir()
    helper.fresh_state { openssl_path = dir .. "/no-such-openssl" }
    local mark = P.mark()

    assert.is_nil(Crypto.pkce_verifier())

    local shown = P.since(mark)
    assert.is_not_nil(shown:find("openssl rand failed", 1, true))
    assert.is_nil(shown:find("failed to read random bytes", 1, true))
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: An HS256 key with quotes and dollar signs still gives the correct signature
  it("gives the correct HS256 signature for a key with quotes and dollar signs", function()
    local key = [[a"b$c]]
    local token = assert(Crypto.jwt_encode({ alg = "HS256", typ = "JWT" }, { sub = "alice" }, key))

    local parts = vim.split(token, ".", { plain = true })
    assert.are.equal(P.base64url(P.hmac_sha256(key, parts[1] .. "." .. parts[2])), parts[3])
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: An unsupported PKCE method logs an error that names the method
  it("logs an error that names an unsupported PKCE method", function()
    local mark = P.mark()
    Crypto.pkce_challenge("abc123", "SHA-512")

    P.wait_message("Unsupported PKCE method: SHA-512", mark)
  end)

  for _, row in ipairs {
    { form = "standard", fn = "base64_encode_standard", output = "Pz8+" },
    { form = "URL-safe", fn = "base64_encode", output = "Pz8-" },
  } do
    -- @scenario specs/behaviours/proto-crypto.feature: A library caller can Base64 encode text in standard or URL-safe form
    it("gives the " .. row.form .. " Base64 of the input text", function()
      assert.are.equal(row.output, (Crypto[row.fn]("??>")))
    end)
  end
end)
