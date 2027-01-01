-- End-to-end examples for authentication and TLS. The requests go through a TLS terminator with certificates that the
-- test makes with openssl, so curl does the TLS and authentication work and the server sees the result on the wire.
local DB = require("kulala.db")
local helper = require("e2e.helper")
local kulala = require("kulala")
local support = require("e2e.http_support")

describe("end-to-end: HTTP authentication and TLS", function()
  local fixture, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(fixture, scratch)
    fixture, scratch = nil, nil
  end)

  ---Returns the Authorization header of each request the server received, in order.
  local function authorizations(server)
    return vim.tbl_map(function(request)
      return request.headers.authorization or ""
    end, server.requests)
  end

  -- The outline "Basic, Digest, NTLM, Negotiate and AWS auth are sent as curl auth flags" is exempt, because its Negotiate
  -- row needs a Kerberos ticket from a KDC. These are the rows this level reaches; they are not bound to the outline.
  for _, row in ipairs {
    { scheme = "Basic", header = "Basic user:secret" },
    { scheme = "Digest", header = "Digest user:secret" },
    { scheme = "NTLM", header = "NTLM user:secret" },
    { scheme = "AWS", header = "AWS AKID SECRETKEY region:us-east-1 service:execute-api" },
  } do
    it("authenticates a request to api.example.com/private with the " .. row.scheme .. " scheme", function()
      local routes = { ["GET /private"] = { status = 200, body = "ok" } }
      if row.scheme == "Digest" then
        routes["GET /private"] = {
          status = 401,
          headers = { ["WWW-Authenticate"] = 'Digest realm="kulala", nonce="abc123", qop="auth", algorithm=MD5' },
        }
      elseif row.scheme == "NTLM" then
        routes["GET /private"] = { status = 401, headers = { ["WWW-Authenticate"] = "NTLM" } }
      end
      fixture = support.https_fixture(routes, { "api.example.com" })
      scratch = support.run_file({
        "GET https://api.example.com/private",
        "Authorization: " .. row.header,
      }, fixture.opts).dir

      local sent = authorizations(fixture.server)
      local last = sent[#sent] or ""
      if row.scheme == "Basic" then
        assert.are.equal("Basic " .. vim.base64.encode("user:secret"), last)
      elseif row.scheme == "Digest" then
        assert.is_not_nil(last:find('^Digest .*username="user"'))
      elseif row.scheme == "NTLM" then
        ---@param value string
        assert.is_not_nil(vim.iter(sent):find(function(value)
          return value:find("^NTLM ") ~= nil
        end))
      else
        assert.is_not_nil(last:find("^AWS4%-HMAC%-SHA256 Credential=AKID/"))
      end
    end)
  end

  -- @scenario specs/behaviours/http-auth-and-tls.feature: verifyHostCertificate false lets a request reach a host with an untrusted certificate
  it("reaches api.example.com with its self-signed certificate once verifyHostCertificate is false", function()
    local server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    local pki_dir = support.scratch()
    local pki = support.self_signed(pki_dir, "api.example.com")
    local tls = support.start_tls(server.port, pki)
    fixture = {
      server = server,
      stop = function()
        tls.stop()
        server.stop()
        vim.fn.delete(pki_dir, "rf")
      end,
    }
    local connect_to = support.connect_to({ "api.example.com" }, tls.port)

    -- Control: without the setting the untrusted certificate is refused and nothing reaches the server.
    local refused = support.run_file({ "GET https://api.example.com/status" }, { additional_curl_options = connect_to })
    vim.fn.delete(refused.dir, "rf")
    assert.are.equal(0, #server.requests)

    local folder = support.scratch()
    vim.fn.writefile({
      vim.json.encode { dev = { SSLConfiguration = { verifyHostCertificate = false } } },
    }, folder .. "/http-client.env.json")
    scratch =
      support.run_file({ "GET https://api.example.com/status" }, { additional_curl_options = connect_to }, folder).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("/status", server.requests[1].target)
  end)

  -- @scenario specs/behaviours/http-auth-and-tls.feature: Configured certificates are presented only to their own host
  it("presents the client certificate to api.example.com and not to other.example.com", function()
    local server = helper.start_server {
      ["GET /a"] = { status = 200, body = "a" },
      ["GET /b"] = { status = 200, body = "b" },
    }
    local pki_dir = support.scratch()
    local pki = support.signed_server(pki_dir, { "api.example.com", "other.example.com" })
    local client = support.client_cert(pki_dir)
    local tls = support.start_tls(server.port, { cert = pki.cert, key = pki.key }, client.cert)
    fixture = {
      server = server,
      stop = function()
        tls.stop()
        server.stop()
        vim.fn.delete(pki_dir, "rf")
      end,
    }
    local opts = {
      certificates = {
        ["api.example.com:443"] = { cert = client.cert, key = client.key, cacert = pki.ca },
        ["other.example.com:443"] = { cacert = pki.ca },
      },
      additional_curl_options = support.connect_to({ "api.example.com", "other.example.com" }, tls.port),
    }
    helper.fresh_state(opts)
    scratch = support.open_named({
      "GET https://api.example.com/a",
      "",
      "###",
      "GET https://other.example.com/b",
    }, "request.http")
    local before = #DB.global_data.responses
    kulala.run_all()
    helper.wait_for("both responses to be shown", function()
      return #DB.global_data.responses >= before + 2 and #server.requests >= 2
    end)

    local presented = {}
    for _, connection in ipairs(tls.connections) do
      presented[connection.sni] = connection.client
    end
    assert.are.equal("kulala-e2e-client", presented["api.example.com"])
    assert.are.equal("-", presented["other.example.com"])
  end)
end)
