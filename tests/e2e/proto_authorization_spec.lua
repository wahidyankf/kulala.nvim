-- End-to-end examples for proto-authorization.feature. Each request goes through the real curl to a loopback server, and
-- each test asserts the headers the server received. Digest and NTLM answer real challenges that the server sends.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

---@param n integer
---@param size integer bytes
---@return string the number as little-endian bytes
local function le_bytes(n, size)
  local out = {}
  for i = 1, size do
    out[i] = string.char(n % 256)
    n = math.floor(n / 256)
  end
  return table.concat(out)
end

---@param text string
---@param pos integer
---@return integer the little-endian 32-bit number at pos
local function read_le32(text, pos)
  local b1, b2, b3, b4 = text:byte(pos, pos + 3)
  return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
end

---A minimal NTLM type 2 message: the signature, the type, an empty target name, the flags and the challenge.
---@param challenge string 8 bytes
---@return string
local function ntlm_type2(challenge)
  return "NTLMSSP\0"
    .. le_bytes(2, 4)
    .. le_bytes(0, 2)
    .. le_bytes(0, 2)
    .. le_bytes(48, 4)
    .. le_bytes(0x00080205, 4) -- NTLM2, NTLM, request target, Unicode
    .. challenge
    .. string.rep("\0", 8)
    .. le_bytes(0, 2)
    .. le_bytes(0, 2)
    .. le_bytes(48, 4)
end

describe("end-to-end: Authorization header forms", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: Basic user and password are sent Base64 encoded
  it("sends Basic user and password Base64 encoded, and never in clear", function()
    server = P.provider { ["GET /secure"] = { status = 200, body = "ok" } }
    scratch = P.open_request { "GET " .. server.url("/secure"), "Authorization: Basic alice:s3cret" }

    P.run_current()

    assert.are.equal("Basic YWxpY2U6czNjcmV0", server.requests[1].headers.authorization)
    for _, value in pairs(server.requests[1].headers) do
      assert.is_nil(value:find("alice:s3cret", 1, true))
    end
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: A Base64 Basic value is sent unchanged
  it("sends a Base64 Basic value unchanged", function()
    server = P.provider { ["GET /secure"] = { status = 200, body = "ok" } }
    scratch = P.open_request { "GET " .. server.url("/secure"), "Authorization: Basic YWxpY2U6czNjcmV0" }

    P.run_current()

    assert.are.equal("Basic YWxpY2U6czNjcmV0", server.requests[1].headers.authorization)
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: Digest user and password answer the digest challenge of the server
  it("answers the digest challenge of the server as alice with s3cret", function()
    server = P.provider {
      ["GET /secure"] = function(request)
        if (request.headers.authorization or ""):find('username="alice"', 1, true) then
          return { status = 200, body = "digest ok" }
        end
        return {
          status = 401,
          headers = { ["WWW-Authenticate"] = 'Digest realm="kulala-e2e", nonce="abc123", qop="auth", algorithm=MD5' },
          body = "",
        }
      end,
    }
    scratch = P.open_request { "GET " .. server.url("/secure"), "Authorization: Digest alice:s3cret" }

    local response = P.run_current()

    assert.are.equal(200, response.response_code)
    assert.are.equal(2, #server.requests)
    local auth = server.requests[2].headers.authorization
    local function param(name)
      return auth:match("[%s,]" .. name .. '="([^"]+)"')
    end
    local ha1 = P.md5_hex("alice:kulala-e2e:s3cret")
    local ha2 = P.md5_hex("GET:" .. param("uri"))
    local nc = auth:match("[%s,]nc=(%x+)")
    local expected = P.md5_hex(ha1 .. ":" .. param("nonce") .. ":" .. nc .. ":" .. param("cnonce") .. ":auth:" .. ha2)
    assert.are.equal(expected, param("response"))
    assert.is_not_nil(helper.result_text():find("digest ok", 1, true))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: NTLM user and password answer the NTLM challenge of the server
  it("answers the NTLM handshake of the server as alice", function()
    local type2 = vim.base64.encode(ntlm_type2("\1\2\3\4\5\6\7\8"))
    local step = 0
    server = P.keepalive_server(function()
      step = step + 1
      if step == 1 then return { status = 401, headers = { ["WWW-Authenticate"] = "NTLM" } } end
      if step == 2 then return { status = 401, headers = { ["WWW-Authenticate"] = "NTLM " .. type2 } } end
      return { status = 200, body = "ntlm ok" }
    end)
    scratch = P.open_request { "GET " .. server.url("/secure"), "Authorization: NTLM alice:s3cret" }

    local response = P.run_current()

    assert.are.equal(200, response.response_code)
    assert.are.equal(3, #server.requests)
    local message = vim.base64.decode(server.requests[3].headers.authorization:match("^NTLM%s+(%S+)$"))
    assert.are.equal(3, read_le32(message, 9))
    local user_utf16 = ("alice"):gsub(".", "%0\0")
    assert.is_not_nil(message:find(user_utf16, 1, true))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: AWS credentials with a session token sign the request
  it("signs an AWS request with a session token for region us-east-1 and service s3", function()
    server = P.provider { ["GET /bucket"] = { status = 200, body = "ok" } }
    scratch = P.open_request {
      "GET " .. server.url("/bucket"),
      "Authorization: AWS exampleKeyId exampleSecret token:exampleToken region:us-east-1 service:s3",
    }

    P.run_current()

    local received = server.requests[1].headers
    assert.is_truthy(received.authorization:find("^AWS4%-HMAC%-SHA256 Credential=exampleKeyId/"))
    assert.is_truthy(received.authorization:find("/us%-east%-1/s3/aws4_request", 1))
    assert.are.equal("exampleToken", received["x-amz-security-token"])
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: Variables in the Authorization header are replaced before sending
  it("replaces the variables in the Authorization header before sending", function()
    server = P.provider { ["GET /secure"] = { status = 200, body = "ok" } }
    scratch = P.open_request {
      "@Username = alice",
      "@Password = s3cret",
      "",
      "GET " .. server.url("/secure"),
      "Authorization: Basic {{Username}}:{{Password}}",
    }

    P.run_current()

    assert.are.equal("Basic YWxpY2U6czNjcmV0", server.requests[1].headers.authorization)
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: An AWS header with only a key and secret signs the request without an error
  it("signs an AWS request with only a key and secret, and shows no error", function()
    server = P.provider { ["GET /bucket"] = { status = 200, body = "ok" } }
    local mark = P.mark()
    scratch = P.open_request { "GET " .. server.url("/bucket"), "Authorization: AWS exampleKeyId exampleSecret" }

    P.run_current()

    assert.is_truthy(server.requests[1].headers.authorization:find("^AWS4%-HMAC%-SHA256 "))
    assert.is_nil(P.since(mark):find("ERROR", 1, true))
  end)
end)
