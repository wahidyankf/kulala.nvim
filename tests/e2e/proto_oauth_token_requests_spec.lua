-- End-to-end examples for proto-oauth-token-requests.feature. A token request goes to a loopback provider, or to a closed
-- port when the scenario says the server refuses connections. A test asserts what the provider received and what the log
-- shows.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

---A self-signed certificate for localhost, so only the additional curl options let the token request through.
local function self_signed(dir)
  P.write(dir .. "/server.ext", "subjectAltName=DNS:localhost,IP:127.0.0.1\n")
  P.openssl {
    "req",
    "-x509",
    "-newkey",
    "rsa:2048",
    "-nodes",
    "-keyout",
    dir .. "/server.key",
    "-out",
    dir .. "/server.crt",
    "-days",
    "2",
    "-subj",
    "/CN=localhost",
    "-addext",
    "subjectAltName=DNS:localhost,IP:127.0.0.1",
  }
  return dir .. "/server.crt", dir .. "/server.key"
end

---The number of times a text appears in a string.
local function count(text, needle)
  local _, n = text:gsub(vim.pesc(needle), "")
  return n
end

describe("end-to-end: OAuth token request options and failures", function()
  local server, scratch, proxy, pki_dir

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    P.restore_prints()
    if proxy then proxy.stop() end
    if pki_dir then vim.fn.delete(pki_dir, "rf") end
    server, scratch, proxy, pki_dir = nil, nil, nil, nil
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: additional_curl_options also apply to OAuth requests
  it("applies additional_curl_options, such as --insecure, to the token request", function()
    pki_dir = P.new_dir()
    local cert, key = self_signed(pki_dir)
    server = P.provider {
      ["POST /token"] = P.json_route { access_token = "access-1", expires_in = 3600 },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    local record_path = pki_dir .. "/records.jsonl"
    proxy = P.start_node_proxy { cert, key, "-", tostring(server.port), record_path }
    helper.fresh_state { additional_curl_options = { "--insecure" } }

    scratch = P.open_request(P.bearer_lines("https://127.0.0.1:" .. proxy.port .. "/api"), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Token URL"] = "https://127.0.0.1:" .. proxy.port .. "/token",
      },
    })
    P.run_current()

    assert.is_not_nil(P.find_request(server, "POST", "/token"))
    assert.are.equal("Bearer access-1", server.requests[#server.requests].headers.authorization)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: A failed token request reports one failure and no timeout 30 seconds later
  it("reports one failure for a refused token request, and no timeout 30 seconds later", function()
    local token_url = "https://127.0.0.1:" .. P.free_port() .. "/token"
    server = P.provider { ["GET /api"] = { status = 200, body = "api ok" } }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Token URL"] = token_url,
      },
    })

    local mark = P.mark()
    require("kulala").run()
    P.wait_message("Request failed: acquire token", mark)
    vim.wait(31000, function()
      return false
    end, 100)

    local log = P.since(mark)
    assert.are.equal(1, count(log, "Request failed: acquire token"))
    assert.are.equal(0, count(log, "Request timeout"))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: A failed token request does not log the password or the client secret
  it("logs a refused password token request without the password or the client secret", function()
    helper.fresh_state { debug = 4 }
    local token_url = "https://127.0.0.1:" .. P.free_port() .. "/token"
    server = P.provider { ["GET /api"] = { status = 200, body = "api ok" } }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Password",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        Username = "alice",
        Password = "hunter2",
        ["Token URL"] = token_url,
      },
    })

    -- The debug lines are written with io.write inside a process callback, so the record reads both outputs.
    local output = P.record_output()
    local mark = P.mark()
    require("kulala").run()
    P.wait_message("Request failed: acquire token", mark)

    local text = table.concat(output, "\n")
    assert.is_not_nil(text:find("Executing request: acquire token", 1, true), "the debug lines were not logged")
    assert.are.equal(1, count(text, "Request failed: acquire token"))
    assert.is_nil(text:find("s3cret", 1, true))
    assert.is_nil(text:find("hunter2", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Client ID and client secret are URL encoded in the token request body
  it("URL encodes the Client ID and the Client Secret in the token request body", function()
    server = P.provider {
      ["POST /token"] = P.json_route { access_token = "access-1", expires_in = 3600 },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client Credentials"] = "in body",
        ["Client ID"] = "id&x",
        ["Client Secret"] = "a&b=c",
        ["Token URL"] = server.url("/token"),
      },
    })

    P.run_current()

    local body = P.find_request(server, "POST", "/token").body
    assert.is_not_nil(body:find("client_id=id%26x", 1, true))
    assert.is_not_nil(body:find("client_secret=a%26b%3Dc", 1, true))
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Username and password are form encoded in the password grant token request body
  it("form encodes the username and the password in the password grant body", function()
    server = P.provider {
      ["POST /token"] = P.json_route { access_token = "access-1", expires_in = 3600 },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Password",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        Username = "user@example.com",
        Password = "p&ss w+rd=%",
        ["Token URL"] = server.url("/token"),
      },
    })

    P.run_current()

    assert.are.equal(
      "client_id=client-1&username=user%40example.com&password=p%26ss%20w%2Brd%3D%25&grant_type=password",
      P.find_request(server, "POST", "/token").body
    )
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Scope and custom request parameters are form encoded in the token request body
  it("form encodes the scope and a custom request parameter in the token request body", function()
    server = P.provider {
      ["POST /token"] = P.json_route { access_token = "access-1", expires_in = 3600 },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Password",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        Username = "alice",
        Password = "hunter2",
        Scope = "read & write",
        ["Custom Request Parameters"] = { audience = { Value = "https://api.example.com/?a=1", Use = "Everywhere" } },
        ["Token URL"] = server.url("/token"),
      },
    })

    P.run_current()

    local body = P.find_request(server, "POST", "/token").body
    assert.is_not_nil(body:find("&scope=read%20%26%20write", 1, true), body)
    assert.is_not_nil(body:find("&audience=https%3A%2F%2Fapi.example.com%2F%3Fa%3D1", 1, true), body)
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Client ID and client secret are form encoded in the Basic authorization header
  it("form encodes the client ID and client secret in the Basic authorization header", function()
    server = P.provider {
      ["POST /token"] = P.json_route { access_token = "access-1", expires_in = 3600 },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "id&x",
        ["Client Secret"] = "a&b=c",
        ["Token URL"] = server.url("/token"),
      },
    })

    P.run_current()

    assert.are.equal(
      "Basic " .. vim.base64.encode("id%26x:a%26b%3Dc"),
      P.find_request(server, "POST", "/token").headers.authorization
    )
  end)

  -- @scenario specs/behaviours/proto-oauth-token-requests.feature: Revoking without a Client Secret key shows a message, not a Lua error
  it("reports the outcome of a revoke for a configuration with no Client Secret key", function()
    server = P.provider {
      ["POST /revoke"] = { status = 200, body = "{}" },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Token URL"] = server.url("/token"),
        ["Revoke URL"] = server.url("/revoke"),
      },
      auth_data = { access_token = "access-1" },
    })

    local output = P.record_output()
    local mark = P.mark()
    -- The Authentication Manager sets the current buffer when it opens (ui/auth_manager.lua), before a key acts.
    require("kulala.db").set_current_buffer()
    require("kulala.cmd.oauth").revoke_token("auth-id")
    P.wait_message("Token revoked for config: auth-id", mark)

    assert.is_nil((table.concat(output, "\n") .. P.since(mark)):find("attempt to", 1, true))
    assert.are.equal("access-1", P.find_request(server, "POST", "/revoke").body:match("token=([^&]*)"))
  end)
end)
