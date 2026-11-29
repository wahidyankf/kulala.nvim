-- Plain unit spec for kulala.cmd.crypto (coverage batch c): the failure paths of the PKCE and JWT helpers. The OpenSSL
-- boundary and the file helpers are doubled, so no process or file is touched.
local Crypto = require("kulala.cmd.crypto")
local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")

describe("kulala.cmd.crypto failure paths", function()
  local errors, removed, snapshot

  before_each(function()
    snapshot = assert:snapshot()
    errors, removed = {}, {}
    stub(Logger, "error", function(message)
      table.insert(errors, message)
    end)
    stub(Crypto.boundary, "remove", function(path)
      table.insert(removed, path)
    end)
    local count = 0
    stub(Crypto.boundary, "tmpname", function()
      count = count + 1
      return "/unit/crypto-" .. count
    end)
  end)

  after_each(function()
    snapshot:revert()
  end)

  it("removes the verifier file when the SHA-256 run fails", function()
    stub(Fs, "write_file", function()
      return true
    end)
    stub(Crypto.boundary, "execute", function()
      return 1
    end)

    assert.is_nil(Crypto.pkce_challenge("abc123", "S256"))
    assert.same({ "Failure to generate PKCE challenge: failed to generate SHA256 hash" }, errors)
    assert.same({ "/unit/crypto-1" }, removed)
  end)

  it("removes the verifier file when the hash output cannot be read", function()
    stub(Fs, "write_file", function()
      return true
    end)
    stub(Crypto.boundary, "execute", function()
      return 0
    end)
    stub(Fs, "read_file", function()
      return nil
    end)

    assert.is_nil(Crypto.pkce_challenge("abc123", "S256"))
    assert.same({ "Failure to generate PKCE challenge: failed to open hash output file" }, errors)
    assert.same({ "/unit/crypto-1" }, removed)
  end)

  it("reports a JWT whose signing input cannot be written", function()
    stub(Fs, "write_file", function()
      return false
    end)

    assert.is_nil(Crypto.jwt_encode({ alg = "HS256", typ = "JWT" }, { sub = "alice" }, "s3cret"))
    assert.same({ "Failure to encode JWT: failed to open temp file" }, errors)
  end)

  it("reports a JWT whose key cannot be written", function()
    local writes = 0
    stub(Fs, "write_file", function()
      writes = writes + 1
      return writes == 1
    end)

    assert.is_nil(Crypto.jwt_encode({ alg = "HS256", typ = "JWT" }, { sub = "alice" }, "s3cret"))
    assert.same({ "Failure to encode JWT: failed to write key temp file" }, errors)
    assert.equal(2, writes)
  end)

  it("reports a verifier whose openssl rand run exits with a non-zero wait status", function()
    stub(Crypto.boundary, "execute", function()
      return 256
    end)
    stub(Fs, "read_file", function()
      return "random-bytes"
    end)

    assert.is_nil(Crypto.pkce_verifier())
    assert.same({ "Failure to generate PKCE verifier: openssl rand failed" }, errors)
  end)

  it("reports a JWT that openssl fails to sign when its wait status is not zero", function()
    stub(Fs, "write_file", function()
      return true
    end)
    stub(Crypto.boundary, "execute", function()
      return 256
    end)
    stub(Fs, "read_file", function()
      return "signature"
    end)

    assert.is_nil(Crypto.jwt_encode({ alg = "RS256", typ = "JWT" }, { sub = "alice" }, "s3cret"))
    assert.same({ "Failure to encode JWT: failed to sign with OpenSSL" }, errors)
  end)

  it("hands an HMAC key to openssl as hex, so the shell reads none of its characters", function()
    local commands = {}
    stub(Fs, "write_file", function()
      return true
    end)
    stub(Crypto.boundary, "execute", function(cmd)
      table.insert(commands, cmd)
      return 0
    end)
    stub(Fs, "read_file", function()
      return "signature"
    end)

    assert.is_truthy(Crypto.jwt_encode({ alg = "HS256", typ = "JWT" }, { sub = "alice" }, 'a"$b'))
    assert.is_truthy(commands[1]:find("-macopt hexkey:61222462", 1, true), commands[1])
  end)
end)
