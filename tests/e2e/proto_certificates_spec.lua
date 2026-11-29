-- End-to-end examples for proto-certificates.feature. Each request runs the real curl against a loopback TLS proxy that
-- runs under node. The proxy asks for a client certificate and records the one curl presented, so a test checks the
-- certificate that really reached the server. The certificates are made by the real openssl for each run.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

---Makes a test certificate authority, a server certificate for the test host names, a client certificate and an
---encrypted copy of its key (password p4ss), and a self-signed certificate for the verification scenario.
---@param dir string
---@return table<string, string> paths by name
local function make_pki(dir)
  local function p(name)
    return dir .. "/" .. name
  end
  P.write(p("server.ext"), "subjectAltName=DNS:localhost,DNS:www.somewhere.com,DNS:api.example.com,IP:127.0.0.1\n")
  P.write(p("client.ext"), "extendedKeyUsage=clientAuth\n")

  P.openssl {
    "req",
    "-x509",
    "-newkey",
    "rsa:2048",
    "-nodes",
    "-keyout",
    p("ca.key"),
    "-out",
    p("ca.pem"),
    "-days",
    "2",
    "-subj",
    "/CN=kulala e2e CA",
  }
  P.openssl {
    "req",
    "-newkey",
    "rsa:2048",
    "-nodes",
    "-keyout",
    p("server.key"),
    "-out",
    p("server.csr"),
    "-subj",
    "/CN=localhost",
  }
  P.openssl {
    "x509",
    "-req",
    "-in",
    p("server.csr"),
    "-CA",
    p("ca.pem"),
    "-CAkey",
    p("ca.key"),
    "-CAcreateserial",
    "-out",
    p("server.crt"),
    "-days",
    "2",
    "-extfile",
    p("server.ext"),
  }
  P.openssl {
    "req",
    "-newkey",
    "rsa:2048",
    "-nodes",
    "-keyout",
    p("client.key"),
    "-out",
    p("client.csr"),
    "-subj",
    "/CN=kulala-client",
  }
  P.openssl {
    "x509",
    "-req",
    "-in",
    p("client.csr"),
    "-CA",
    p("ca.pem"),
    "-CAkey",
    p("ca.key"),
    "-CAcreateserial",
    "-out",
    p("client.crt"),
    "-days",
    "2",
    "-extfile",
    p("client.ext"),
  }
  P.openssl { "rsa", "-in", p("client.key"), "-aes256", "-passout", "pass:p4ss", "-out", p("client_enc.key") }
  P.openssl {
    "req",
    "-x509",
    "-newkey",
    "rsa:2048",
    "-nodes",
    "-keyout",
    p("self.key"),
    "-out",
    p("self.crt"),
    "-days",
    "2",
    "-subj",
    "/CN=localhost",
    "-addext",
    "subjectAltName=DNS:localhost",
  }
  return setmetatable({}, {
    __index = function(_, name)
      return p(name)
    end,
  })
end

---@param cert_path string
---@return string the SHA-256 fingerprint of a certificate, in the form node reports
local function fingerprint(cert_path)
  local out = P.openssl { "x509", "-in", cert_path, "-noout", "-fingerprint", "-sha256" }
  return (out:match("Fingerprint=(%S+)"))
end

describe("end-to-end: client certificates and verification", function()
  local server, proxy, scratch, pki

  before_each(function()
    helper.fresh_state {}
    pki = make_pki(P.new_dir())
  end)

  after_each(function()
    helper.finish(server, scratch)
    if proxy then proxy.stop() end
    if pki then vim.fn.delete(pki["ca.pem"]:match("^(.*)/"), "rf") end
    server, proxy, scratch, pki = nil, nil, nil, nil
  end)

  ---Starts the mTLS proxy in front of the server, and returns the path of its record file.
  local function start_proxy(ca)
    local record_path = P.new_dir() .. "/records.jsonl"
    proxy = P.start_node_proxy { pki["server.crt"], pki["server.key"], ca or "-", tostring(server.port), record_path }
    return record_path
  end

  local function check_presented(record_path, cert_path)
    local presented = P.read_records(record_path)
    assert.is_true(#presented >= 1, "the proxy recorded no connection")
    assert.are.equal(fingerprint(cert_path), presented[#presented].fingerprint256)
  end

  -- @scenario specs/behaviours/proto-certificates.feature: Client certificate is chosen by host, host and port, or wildcard
  it("presents the client certificate of an entry named by host", function()
    server = P.provider { ["GET /api"] = { status = 200, body = "ok" } }
    local record_path = start_proxy(pki["ca.pem"])
    helper.fresh_state {
      certificates = {
        localhost = { cert = pki["client.crt"], key = pki["client.key"], cacert = pki["ca.pem"] },
      },
      additional_curl_options = { "--connect-to", "localhost:443:127.0.0.1:" .. proxy.port },
    }
    scratch = P.open_request { "GET https://localhost/api" }

    local response = P.run_current()

    assert.are.equal(200, response.response_code)
    check_presented(record_path, pki["client.crt"])
  end)

  -- @scenario specs/behaviours/proto-certificates.feature: Client certificate is chosen by host, host and port, or wildcard
  it("presents the client certificate of an entry named by host and port", function()
    server = P.provider { ["GET /api"] = { status = 200, body = "ok" } }
    local record_path = start_proxy(pki["ca.pem"])
    helper.fresh_state {
      certificates = {
        ["www.somewhere.com:8443"] = { cert = pki["client.crt"], key = pki["client.key"], cacert = pki["ca.pem"] },
      },
      additional_curl_options = { "--connect-to", "www.somewhere.com:8443:127.0.0.1:" .. proxy.port },
    }
    scratch = P.open_request { "GET https://www.somewhere.com:8443/api" }

    local response = P.run_current()

    assert.are.equal(200, response.response_code)
    check_presented(record_path, pki["client.crt"])
  end)

  -- @scenario specs/behaviours/proto-certificates.feature: Client certificate is chosen by host, host and port, or wildcard
  it("presents the client certificate of a wildcard entry", function()
    server = P.provider { ["GET /items"] = { status = 200, body = "ok" } }
    local record_path = start_proxy(pki["ca.pem"])
    helper.fresh_state {
      certificates = {
        ["*.example.com"] = { cert = pki["client.crt"], key = pki["client.key"], cacert = pki["ca.pem"] },
      },
      additional_curl_options = { "--connect-to", "api.example.com:443:127.0.0.1:" .. proxy.port },
    }
    scratch = P.open_request { "GET https://api.example.com/items" }

    local response = P.run_current()

    assert.are.equal(200, response.response_code)
    check_presented(record_path, pki["client.crt"])
  end)

  -- @scenario specs/behaviours/proto-certificates.feature: The cert file and key file are presented to the server
  it("presents the cert file, and proves it with the key file, to the server", function()
    server = P.provider { ["GET /api"] = { status = 200, body = "ok" } }
    local record_path = start_proxy(pki["ca.pem"])
    helper.fresh_state {
      certificates = {
        localhost = { cert = pki["client.crt"], key = pki["client.key"], cacert = pki["ca.pem"] },
      },
      additional_curl_options = { "--connect-to", "localhost:443:127.0.0.1:" .. proxy.port },
    }
    scratch = P.open_request { "GET https://localhost/api" }

    P.run_current()

    -- The proxy accepts the connection only when the client proves the key, so the record shows the handshake passed.
    check_presented(record_path, pki["client.crt"])
    assert.are.equal("kulala-client", P.read_records(record_path)[1].subject)
  end)

  -- @scenario specs/behaviours/proto-certificates.feature: Certificate verification is skipped when verifyHostCertificate is false
  it("completes the request and shows the response when verifyHostCertificate is false", function()
    server = P.provider { ["GET /api"] = { status = 200, body = "self-signed ok" } }
    -- The proxy presents the self-signed certificate and asks for no client certificate.
    proxy = P.start_node_proxy {
      pki["self.crt"],
      pki["self.key"],
      "-",
      tostring(server.port),
      P.new_dir() .. "/records.jsonl",
    }
    helper.fresh_state { additional_curl_options = { "--connect-to", "localhost:8443:127.0.0.1:" .. proxy.port } }
    scratch = P.open_request { "GET https://localhost:8443/api" }
    P.write(
      scratch .. "/http-client.env.json",
      vim.json.encode { dev = { SSLConfiguration = { verifyHostCertificate = false } } }
    )
    local mark = P.mark()

    local response = P.run_current()

    assert.are.equal(200, response.response_code)
    assert.is_not_nil(helper.result_text():find("self-signed ok", 1, true))
    assert.is_nil(P.since(mark):find("certificate", 1, true))
  end)

  -- @scenario specs/behaviours/proto-certificates.feature: A CA file and a certificate password from the entry are used
  it("checks the server against the CA file and unlocks the client key with the password", function()
    server = P.provider { ["GET /items"] = { status = 200, body = "ok" } }
    local record_path = start_proxy(pki["ca.pem"])
    helper.fresh_state {
      certificates = {
        ["api.example.com"] = {
          cacert = pki["ca.pem"],
          cert = pki["client.crt"],
          key = pki["client_enc.key"],
          password = "p4ss",
        },
      },
      additional_curl_options = { "--connect-to", "api.example.com:443:127.0.0.1:" .. proxy.port },
    }
    scratch = P.open_request { "GET https://api.example.com/items" }

    local response = P.run_current()

    assert.are.equal(200, response.response_code)
    check_presented(record_path, pki["client.crt"])
  end)
end)
