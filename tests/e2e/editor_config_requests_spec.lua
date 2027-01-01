-- End-to-end examples for the options that change how requests run. A custom curl_path points at a small script that
-- records its arguments and then runs the real curl, so the test sees the command line and the request together.
local CMD = require("kulala.cmd")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local P = require("e2e.proto_helper")
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local http_support = require("e2e.http_support")
local kulala = require("kulala")

local REAL_CURL = vim.fn.exepath("curl")

local function sent(server)
  return vim.tbl_map(
    ---@param request kulala.test.ReceivedRequest
    function(request)
      return request.method .. " " .. request.target
    end,
    server.requests
  )
end

-- Writes a curl stand-in that appends each argument line to log, then runs the real curl with the same arguments.
local function curl_wrapper(dir, log)
  local path = dir .. "/curl-wrapper.sh"
  vim.fn.writefile(
    { "#!/bin/sh", "printf '%s\\n' \"$@\" >> '" .. log .. "'", "exec '" .. REAL_CURL .. '\' "$@"' },
    path
  )
  vim.fn.setfperm(path, "rwxr-xr-x")
  return path
end

-- Waits until the run has settled and the plugin shows the response of its last request.
local function wait_for_run(server, n)
  helper.wait_for("the run to settle", function()
    return #server.requests >= n and CMD.queue.status ~= "running" and vim.fn.bufnr(require("kulala.globals").UI_ID) > 0
  end)
end

describe("end-to-end: options that change how requests run", function()
  local server, scratch, tools

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    if server then server.stop() end
    helper.finish(server, scratch)
    if tools then vim.fn.delete(tools, "rf") end
    server, scratch, tools = nil, nil, nil
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: curl_path and grpcurl_path choose the tool binary that runs requests
  it("runs the request with the custom curl_path binary", function()
    tools = vim.fn.tempname()
    vim.fn.mkdir(tools, "p")
    local log = tools .. "/argv.log"
    local wrapper = curl_wrapper(tools, log)
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    helper.fresh_state { curl_path = wrapper }
    scratch = helper.open_http_file { "GET " .. server.url("/status") }

    kulala.run()
    wait_for_run(server, 1)

    assert.are.same({ "GET /status" }, sent(server))
    assert.is_truthy(vim.fn.readfile(log)[1])
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: additional_curl_options adds its flags to every curl run
  it("adds the --compressed flag to both curl runs", function()
    tools = vim.fn.tempname()
    vim.fn.mkdir(tools, "p")
    local log = tools .. "/argv.log"
    server = helper.start_server {
      ["GET /a"] = { status = 200, body = "{}" },
      ["GET /b"] = { status = 200, body = "{}" },
    }
    helper.fresh_state { curl_path = curl_wrapper(tools, log), additional_curl_options = { "--compressed" } }
    scratch = helper.open_http_file {
      "### a",
      "GET " .. server.url("/a"),
      "",
      "### b",
      "GET " .. server.url("/b"),
    }

    kulala.run_all()
    wait_for_run(server, 2)

    local flags = vim
      .iter(vim.fn.readfile(log))
      :filter(function(line)
        return line == "--compressed"
      end)
      :totable()
    assert.are.equal(2, #flags)
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: environment_scope and default_env set request variable scope and the default environment
  it("uses the prod environment when a run has no environment selected and default_env is prod", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    helper.fresh_state { default_env = "prod" }
    scratch = helper.open_http_file { "GET http://{{host}}/status" }
    vim.fn.writefile(
      { '{"dev": {"host": "127.0.0.1:1"}, "prod": {"host": "127.0.0.1:' .. server.port .. '"}}' },
      scratch .. "/http-client.env.json"
    )

    kulala.run()
    wait_for_run(server, 1)

    assert.are.same({ "GET /status" }, sent(server))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: custom_dynamic_variables adds a dollar variable you define
  it("sends the text of a custom dollar variable in the request body", function()
    server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
    helper.fresh_state {
      custom_dynamic_variables = {
        ["$myValue"] = function()
          return "fixed-value"
        end,
      },
    }
    scratch = helper.open_http_file { "POST " .. server.url("/echo"), "Content-Type: text/plain", "", "{{$myValue}}" }

    kulala.run()
    wait_for_run(server, 1)

    assert.are.equal("fixed-value", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: request_timeout ends a request that runs past the limit
  it("ends a request that runs past request_timeout with a timeout error", function()
    server = helper.start_server { ["GET /slow"] = { status = 200, body = "{}", delay_ms = 2000 } }
    helper.fresh_state { request_timeout = 500 }
    scratch = helper.open_http_file { "GET " .. server.url("/slow") }
    kulala.run()
    wait_for_run(server, 1)

    assert.is_not_nil(helper.result_text():find("Code: 124", 1, true))
    assert.is_not_nil(helper.result_text():find("Status: 124", 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: halt_on_error stops a request sequence at the first failure
  it("does not send the third request after the second one fails", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "{}" },
      ["GET /two"] = { status = 500, body = "{}" },
      ["GET /three"] = { status = 200, body = "{}" },
    }
    helper.fresh_state { halt_on_error = true }
    scratch = helper.open_http_file {
      "### one",
      "GET " .. server.url("/one"),
      "",
      "### two",
      "GET " .. server.url("/two"),
      "",
      "### three",
      "GET " .. server.url("/three"),
    }

    kulala.run_all()
    wait_for_run(server, 2)

    assert.are.same({ "GET /one", "GET /two" }, sent(server))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: urlencode options control how query values are escaped
  it("escapes the query value as urlencode always asks", function()
    server = helper.start_server { ["GET /search"] = { status = 200, body = "{}" } }
    helper.fresh_state { urlencode = "always" }
    scratch = helper.open_http_file { "GET " .. server.url("/search") .. "?q=a b" }

    kulala.run()
    wait_for_run(server, 1)

    assert.are.equal("/search?q=a%20b", server.requests[1].target)
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: urlencode options control how query values are escaped
  it("keeps an encoded query value as it is when urlencode skipencoded is set", function()
    server = helper.start_server { ["GET /search"] = { status = 200, body = "{}" } }
    helper.fresh_state { urlencode = "skipencoded" }
    scratch = helper.open_http_file { "GET " .. server.url("/search") .. "?q=a%20b" }

    kulala.run()
    wait_for_run(server, 1)

    assert.are.equal("/search?q=a%20b", server.requests[1].target)
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: write_cookies saves response cookies to the cookie jar
  it("saves the cookie a response sets to the cookie jar", function()
    server = helper.start_server {
      ["GET /login"] = { status = 200, headers = { ["Set-Cookie"] = "session=abc; Path=/" }, body = "{}" },
    }
    helper.fresh_state { write_cookies = true }
    scratch = helper.open_http_file { "GET " .. server.url("/login") }

    kulala.run()
    wait_for_run(server, 1)

    local jar = table.concat(vim.fn.readfile(GLOBALS.COOKIES_JAR_FILE), "\n")
    assert.is_truthy(jar:find("session", 1, true))
    assert.is_truthy(jar:find("abc", 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: contenttypes sets the formatter used for a content type
  it("formats a JSON response with jq when the content type is application/json", function()
    server = helper.start_server {
      ["GET /json"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"a":1}' },
    }
    helper.fresh_state {}
    scratch = helper.open_http_file { "GET " .. server.url("/json") }

    kulala.run()
    wait_for_run(server, 1)

    assert.is_not_nil(helper.result_text():find('"a": 1', 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: format_json_on_redirect formats JSON written to a file
  it("writes the JSON response to the redirect file with indentation", function()
    server = helper.start_server {
      ["GET /data"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"a":1}' },
    }
    helper.fresh_state { format_json_on_redirect = true }
    scratch = helper.open_http_file { "GET " .. server.url("/data") }
    -- the redirect names the file beside the http file, so the test can read it back
    vim.api.nvim_buf_set_lines(0, 1, 1, false, { "", ">> " .. scratch .. "/out.json" })

    kulala.run()
    wait_for_run(server, 1)

    -- the redirect is written after the response is shown, so the test waits for the formatted file
    helper.wait_for("the redirect file to hold the formatted JSON", function()
      return vim.fn.filereadable(scratch .. "/out.json") == 1
        and table.concat(vim.fn.readfile(scratch .. "/out.json"), "\n"):find('"a": 1', 1, true) ~= nil
    end)
    local written = table.concat(vim.fn.readfile(scratch .. "/out.json"), "\n")
    assert.is_truthy(written:find('"a": 1', 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: before_request can stop a request before it is sent
  it("does not send a request that before_request returns false for", function()
    server = helper.start_server { ["GET /blocked"] = { status = 200, body = "{}" } }
    helper.fresh_state {
      before_request = function(request)
        return not request.url:find("/blocked", 1, true)
      end,
    }
    scratch = helper.open_http_file { "GET " .. server.url("/blocked") }

    kulala.run()
    helper.wait_for("the run to settle", function()
      return CMD.queue.status ~= "running"
    end, 2000)

    assert.are.same({}, sent(server))
  end)
end)

describe("end-to-end: request sending options with TLS, tools, scope and debug", function()
  local server, scratch, tls, tls_dir, tool_dir

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    if tls then tls.stop() end
    if server then server.stop() end
    helper.finish(nil, scratch)
    if tls_dir then vim.fn.delete(tls_dir, "rf") end
    if tool_dir then vim.fn.delete(tool_dir, "rf") end
    server, scratch, tls, tls_dir, tool_dir = nil, nil, nil, nil, nil
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: vscode_rest_client_environmentvars reads variables from VS Code settings
  it("sends the request to the host that the VS Code settings file defines", function()
    tls_dir = http_support.scratch()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    local pki = http_support.signed_server(tls_dir, { "example.test" })
    tls = http_support.start_tls(server.port, pki)
    helper.fresh_state {
      vscode_rest_client_environmentvars = true,
      certificates = { ["example.test:443"] = { cacert = pki.ca } },
      additional_curl_options = http_support.connect_to({ "example.test" }, tls.port),
    }
    scratch = helper.open_http_file { "GET https://{{host}}/status" }
    vim.fn.mkdir(scratch .. "/.vscode", "p")
    vim.fn.writefile(
      { vim.json.encode { ["rest-client.environmentVariables"] = { ["$shared"] = { host = "example.test" } } } },
      scratch .. "/.vscode/settings.json"
    )

    P.run_current()

    assert.equal("/status", server.requests[1].target)
    helper.wait_for("the TLS terminator to record the request", function()
      return #tls.connections >= 1
    end)
    assert.equal("example.test", tls.connections[1].sni)
  end)

  local SCOPE_ROWS = {
    { scope = "document", seen = "the value one" },
    { scope = "request", seen = "no value from the first request" },
  }

  for _, row in ipairs(SCOPE_ROWS) do
    -- @scenario specs/behaviours/editor-config-requests.feature: variables_scope decides which requests see a variable set earlier
    it("with variables_scope " .. row.scope .. " the second request sees " .. row.seen, function()
      server = helper.start_server {
        ["GET /first"] = { status = 200, body = "{}" },
        ["GET /one"] = { status = 200, body = "{}" },
      }
      helper.fresh_state { variables_scope = row.scope }
      scratch = helper.open_http_file {
        "@token=one",
        "GET " .. server.url("/first"),
        "###",
        "GET " .. server.url("/{{token}}"),
      }

      kulala.run_all()
      helper.wait_for("the run to settle", function()
        return CMD.queue.status ~= "running" and #server.requests >= 1
      end)
      vim.wait(300)

      local targets = vim.tbl_map(function(request)
        return request.target
      end, server.requests)
      if row.scope == "document" then
        assert.is_true(vim.tbl_contains(targets, "/one"), "the second request did not read the value one")
      else
        assert.is_false(vim.tbl_contains(targets, "/one"), "the second request read the first request's value")
      end
    end)
  end

  -- @scenario specs/behaviours/editor-config-requests.feature: certificates set the client certificate, key and CA file for a host
  it("presents the client certificate and key and trusts the CA file for the configured host", function()
    tls_dir = http_support.scratch()
    server = helper.start_server { ["GET /secure"] = { status = 200, body = "{}" } }
    local pki = http_support.signed_server(tls_dir, { "example.test" })
    local client = http_support.client_cert(tls_dir)
    tls = http_support.start_tls(server.port, pki, pki.ca) -- the terminator asks each client for a certificate
    helper.fresh_state {
      certificates = {
        ["example.test:443"] = { cert = client.cert, key = client.key, cacert = pki.ca },
      },
      additional_curl_options = http_support.connect_to({ "example.test" }, tls.port),
    }
    scratch = helper.open_http_file { "GET https://example.test/secure" }

    P.run_current()

    assert.equal("/secure", server.requests[1].target)
    helper.wait_for("the TLS terminator to record the client", function()
      return #tls.connections >= 1
    end)
    assert.equal("example.test", tls.connections[1].sni)
    assert.equal("kulala-e2e-client", tls.connections[1].client)
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: node_path_resolver sets NODE_PATH for JavaScript scripts
  it("runs the JavaScript pre-request script with the NODE_PATH the resolver returns", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    S.fresh {
      scripts = {
        node_path_resolver = function()
          return "/opt/lib/node"
        end,
      },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        "  client.log(process.env.NODE_PATH);",
        "%}",
        "",
        "GET " .. server.url("/status"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_not_nil(S.last_response().script_pre_output:find("/opt/lib/node", 1, true))
  end)

  local DEBUG_ROWS = {
    { level = 0, shown = false },
    { level = 4, shown = true },
  }

  for _, row in ipairs(DEBUG_ROWS) do
    -- @scenario specs/behaviours/editor-config-requests.feature: The debug level decides which notices are shown
    it(
      "with debug "
        .. row.level
        .. " the debug notice of a sign-in request is "
        .. (row.shown and "shown" or "not shown"),
      function()
        server = helper.start_server {
          ["POST /token"] = P.json_route { access_token = "token-1", expires_in = 3600 },
          ["GET /api"] = { status = 200, body = "api ok" },
        }
        helper.fresh_state { debug = row.level }
        local mark = P.mark()
        scratch = P.open_request(P.bearer_lines(server.url("/api")), {
          config = {
            ["Grant Type"] = "Client Credentials",
            ["Client ID"] = "client-1",
            ["Client Secret"] = "s3cret",
            ["Token URL"] = server.url("/token"),
          },
        })

        P.run_current()

        assert.equal(row.shown, P.since(mark):find("Executing request", 1, true) ~= nil)
      end
    )
  end

  -- @scenario specs/behaviours/editor-config-requests.feature: curl_path and grpcurl_path choose the tool binary that runs requests
  it("runs the request with the grpcurl_path binary", function()
    tool_dir = P.new_dir()
    local marker = tool_dir .. "/grpcurl-ran"
    local tool = P.write_script(tool_dir .. "/custom-grpcurl", 'touch "' .. marker .. '"')
    helper.fresh_state { grpcurl_path = tool }
    scratch = helper.open_http_file { "GRPC localhost:50051 list" }

    kulala.run()
    helper.wait_for("the custom grpcurl binary to run", function()
      return vim.fn.filereadable(marker) == 1
    end)
    assert.equal(1, vim.fn.filereadable(marker))
  end)

  local ENV_ROWS = {
    { scope = "b", seen = false },
    { scope = "g", seen = true },
  }

  for _, row in ipairs(ENV_ROWS) do
    -- @scenario specs/behaviours/editor-config-requests.feature: environment_scope and default_env set request variable scope and the default environment
    it(
      "with environment_scope "
        .. row.scope
        .. " a variable saved in one buffer is "
        .. (row.seen and "seen" or "not seen")
        .. " in another",
      function()
        server = helper.start_server {
          ["GET /a"] = { status = 200, body = "{}" },
          ["GET /abc"] = { status = 200, body = "{}" },
        }
        helper.fresh_state { environment_scope = row.scope }
        scratch = helper.open_http_file { "# @prompt myvar", "GET " .. server.url("/a") }
        -- the user types the value at the prompt that the request raises
        helper.type_at_prompt("abc")
        kulala.run()
        helper.wait_for("the prompted request to reach the server", function()
          return #server.requests >= 1 and CMD.queue.status ~= "running"
        end)

        http_support.open_named({ "GET " .. server.url("/{{myvar}}") }, "other.http", scratch)
        kulala.run()
        if row.seen then
          helper.wait_for("the other buffer to send the saved value", function()
            ---@param request kulala.test.ReceivedRequest
            return vim.iter(server.requests):any(function(request)
              return request.target == "/abc"
            end)
          end)
        else
          helper.wait_for("the other buffer's run to settle", function()
            return CMD.queue.status ~= "running"
          end)
          vim.wait(300)
        end

        ---@param request kulala.test.ReceivedRequest
        local seen = vim.iter(server.requests):any(function(request)
          return request.target == "/abc"
        end)
        assert.equal(row.seen, seen)
      end
    )
  end

  -- @scenario specs/behaviours/editor-config-requests.feature: websocat_path and openssl_path choose the tool binaries
  it("opens the WebSocket connection with the custom websocat_path binary", function()
    tool_dir = P.new_dir()
    local marker = tool_dir .. "/websocat-ran"
    local tool = P.write_script(tool_dir .. "/custom-websocat", 'touch "' .. marker .. '"\nsleep 1')
    helper.fresh_state { websocat_path = tool }
    scratch = helper.open_http_file { "WS wss://echo.example.test" }
    local before = #DB.global_data.responses

    kulala.run()
    helper.wait_for("the custom websocat binary to run", function()
      return vim.fn.filereadable(marker) == 1
    end)
    -- the fake tool exits after a second; the run ends with it, so the test waits for that before it cleans up
    -- the run is recorded when it starts, so the test waits for the fake tool to exit and for its scheduled callbacks
    local WS = require("kulala.cmd.websocket")
    helper.wait_for("the WebSocket run to end", function()
      return #DB.global_data.responses > before and WS.response.code ~= nil and CMD.queue.status ~= "running"
    end)
    vim.wait(100, function()
      return false
    end)
    assert.equal(1, vim.fn.filereadable(marker))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: websocat_path and openssl_path choose the tool binaries
  it("signs the JWT of an OAuth2 sign-in with the custom openssl_path binary", function()
    tool_dir = P.new_dir()
    local log = tool_dir .. "/openssl-args.txt"
    local real_openssl = vim.fn.exepath("openssl")
    local wrapper = P.write_script(
      tool_dir .. "/openssl-wrapper",
      [[echo "$@" >> ']] .. log .. [[' ]] .. "\n" .. [[exec ']] .. real_openssl .. [[' "$@"]]
    )
    server = helper.start_server {
      ["POST /token"] = P.json_route { access_token = "token-1", expires_in = 3600 },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    helper.fresh_state { openssl_path = wrapper }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = {
        ["Grant Type"] = "Client Credentials",
        ["Client ID"] = "client-1",
        ["Client Secret"] = "s3cret",
        ["Client Credentials"] = "jwt",
        JWT = { header = { alg = "HS256", typ = "JWT" }, payload = { sub = "client-1" } },
        ["Token URL"] = server.url("/token"),
      },
    })

    P.run_current()

    assert.is_not_nil(table.concat(P.lines(log), "\n"):find("dgst", 1, true))
    local token_request = assert(P.find_request(server, "POST", "/token"))
    assert.is_not_nil(token_request.body:find("assertion=", 1, true))
  end)
end)
