-- End-to-end examples for the PKCE challenge and JWT signing of OAuth requests. The values come from the plugin's crypto
-- module, which runs the real openssl binary; the expected values come from separate openssl runs, and the signatures
-- are checked with openssl too. These scenarios do not send a request, so no server is started.
local crypto = require("kulala.cmd.crypto")
local helper = require("e2e.helper")
local support = require("e2e.http_support")

describe("end-to-end: HTTP OAuth PKCE and JWT signing", function()
  local scratch

  before_each(function()
    helper.fresh_state {}
    scratch = support.scratch()
  end)

  after_each(function()
    helper.finish(nil, scratch)
    scratch = nil
  end)

  ---Runs openssl with the given input and returns its raw standard output.
  local function openssl(args, input)
    local done = vim.system(vim.list_extend({ "openssl" }, args), { stdin = input, cwd = scratch }):wait(30000)
    assert(done.code == 0, "openssl failed: " .. (done.stderr or ""))
    return done.stdout
  end

  ---Encodes raw bytes as base64url without padding, as RFC 7636 and RFC 7515 describe.
  local function base64url(raw)
    local encoded = vim.base64.encode(raw):gsub("+", "-"):gsub("/", "_"):gsub("=+$", "")
    return encoded
  end

  ---Writes raw bytes to a file.
  local function write_bytes(path, bytes)
    local handle = assert(io.open(path, "wb"))
    handle:write(bytes)
    handle:close()
  end

  ---Decodes a base64url segment of a JWT.
  local function decode_segment(segment)
    local standard = segment:gsub("-", "+"):gsub("_", "/")
    return vim.base64.decode(standard .. string.rep("=", (4 - #standard % 4) % 4))
  end

  ---Returns the message of each error the plugin logged during a call, and the call's result.
  local function logged_errors(call)
    local notices = helper.record_log()
    local result = call()
    helper.restore_log()
    local errors = vim.tbl_filter(function(notice)
      return notice.level == vim.log.levels.ERROR
    end, notices)
    return result, vim.tbl_map(function(notice)
      return notice.message
    end, errors)
  end

  -- @scenario specs/behaviours/http-oauth-crypto.feature: PKCE challenge uses S256 by default and plain returns the verifier unchanged
  for _, row in ipairs {
    { method = nil, label = "not set" },
    { method = "plain", label = "plain" },
  } do
    it("returns the code challenge for method " .. row.label .. " as the scenario says", function()
      local challenge = crypto.pkce_challenge("test-verifier", row.method)

      if row.method == "plain" then
        assert.are.equal("test-verifier", challenge)
      else
        local expected = base64url(openssl({ "dgst", "-sha256", "-binary" }, "test-verifier"))
        assert.are.equal(expected, challenge)
      end
    end)
  end

  -- @scenario specs/behaviours/http-oauth-crypto.feature: An unsupported PKCE method or JWT algorithm logs an error
  it("logs an error for the PKCE code challenge method XYZ", function()
    local challenge, errors = logged_errors(function()
      return crypto.pkce_challenge("test-verifier", "XYZ")
    end)

    assert.is_nil(challenge)
    assert.are.same({ "Unsupported PKCE method: XYZ" }, errors)
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: An unsupported PKCE method or JWT algorithm logs an error
  it("logs an error for the JWT algorithm ES999", function()
    local token, errors = logged_errors(function()
      return crypto.jwt_encode({ alg = "ES999", typ = "JWT" }, { iss = "kulala-e2e" }, "key")
    end)

    assert.is_nil(token)
    assert.are.same({ "Unsupported Algorithm: ES999" }, errors)
  end)

  -- @scenario specs/behaviours/http-oauth-crypto.feature: JWT is signed with HS256 or RS256
  for _, algorithm in ipairs { "HS256", "RS256" } do
    it("signs a JWT with " .. algorithm .. " and openssl verifies the signature", function()
      local key = "kulala-e2e-secret"
      if algorithm == "RS256" then key = openssl({ "genrsa", "-traditional", "2048" }, nil) end
      local token =
        assert(crypto.jwt_encode({ alg = algorithm, typ = "JWT" }, { iss = "kulala-e2e", sub = "tester" }, key))
      assert.is_not_nil(token)

      local segments = vim.split(token, ".", { plain = true })
      assert.are.equal(3, #segments)
      assert.are.equal(algorithm, vim.json.decode(decode_segment(segments[1])).alg)

      local signing_input = segments[1] .. "." .. segments[2]
      local signature = decode_segment(segments[3])
      if algorithm == "RS256" then
        local key_file, pub_file = scratch .. "/key.pem", scratch .. "/pub.pem"
        vim.fn.writefile(vim.split(key, "\n"), key_file)
        openssl({ "rsa", "-in", key_file, "-pubout", "-out", pub_file }, nil)
        local input_file, sig_file = scratch .. "/input.txt", scratch .. "/sig.bin"
        write_bytes(input_file, signing_input)
        write_bytes(sig_file, signature)
        local verify_cmd = { "openssl", "dgst", "-sha256", "-verify", pub_file, "-signature", sig_file, input_file }
        local verified = vim.system(verify_cmd, { text = true }):wait(30000)
        assert.are.equal(0, verified.code)
      else
        local hex = key:gsub(".", function(c)
          return ("%02x"):format(c:byte())
        end)
        local expected =
          openssl({ "dgst", "-sha256", "-mac", "HMAC", "-macopt", "hexkey:" .. hex, "-binary" }, signing_input)
        assert.are.equal(expected, signature)
      end
    end)
  end
end)
