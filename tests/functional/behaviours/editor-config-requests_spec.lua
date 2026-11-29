---@diagnostic disable: undefined-field, redefined-local
local CONFIG = require("kulala.config")
local CRYPTO = require("kulala.cmd.crypto")
local DB = require("kulala.db")
local kulala = require("kulala")

local h = require("test_helper")

-- Real temp files, real buffers and real processes: the request scripts run in node, and the fake tools below are
-- shell scripts that record that they ran. The curl command is the stubbed one, as in the other integration specs.
local function last_response()
  return DB.global_data.responses[#DB.global_data.responses]
end

local function new_dir(name)
  local dir = vim.fn.tempname() .. "-" .. name
  vim.fn.mkdir(dir .. "/api", "p")
  return dir
end

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

-- Writes an executable shell script at path, so the plugin can run it as a tool binary.
local function write_tool(path, lines)
  write_lines(path, lines)
  vim.fn.setfperm(path, "rwxr-xr-x")
  return path
end

local function read_text(path)
  return vim.fn.filereadable(path) == 1 and table.concat(vim.fn.readfile(path), "\n") or ""
end

-- The body that a sent curl command uploads, read from its real body file.
local function uploaded_body(cmd)
  for i, arg in ipairs(cmd) do
    if arg == "--data-binary" then return table.concat(vim.fn.readfile(cmd[i + 1]:sub(2)), "\n") end
  end
end

describe("request sending options, integration", function()
  local curl, system, output, dir, saved_options, sent, shown, snapshot

  -- The request file must exist on disk, or the plugin takes the working directory as the request folder.
  local function request_buf(lines, path)
    write_lines(path, lines)
    h.create_buf(lines, path)
  end

  local function run_and_wait(n)
    DB.set_current_buffer() -- the request's own buffer, so its folder is the one the env files are read from
    kulala.run()
    vim.wait(5000, function()
      return #DB.global_data.responses >= n and curl.requests_no >= n
    end, 10)
  end

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        table.insert(sent, vim.deepcopy(sys.args.cmd))
        curl.request(sys)
      end,
    })
    sent = {}
    shown = {}
    snapshot = assert:snapshot()
    stub(vim, "print", function(message)
      table.insert(shown, message)
    end)
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
    DB.global_data.responses = {}
    DB.data = nil
    vim.g.kulala_selected_env = nil
    dir = new_dir("editor-config")
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    snapshot:revert() -- before output.reset: the snapshot holds the Output stub of vim.print
    output.reset()
    CONFIG.options = saved_options
    DB.data = nil
    vim.g.kulala_selected_env = nil
    vim.fn.delete(dir, "rf")
  end)

  for _, row in ipairs {
    { option = "curl_path", tool = "curl", action = "run", lines = { "GET https://api.example.com/status" } },
    { option = "grpcurl_path", tool = "grpcurl", action = "run", lines = { "GRPC localhost:50051 list" } },
  } do
    -- @scenario specs/behaviours/editor-config-requests.feature: curl_path and grpcurl_path choose the tool binary that runs requests
    it("runs the request with the " .. row.option .. " binary", function()
      local marker = dir .. "/" .. row.tool .. "-ran"
      local tool = write_tool(dir .. "/custom-" .. row.tool, { "#!/bin/sh", 'touch "' .. marker .. '"' })
      CONFIG.set { [row.option] = tool }
      request_buf(row.lines, dir .. "/api/test.http")

      DB.set_current_buffer()
      kulala.run()
      vim.wait(5000, function()
        return vim.fn.filereadable(marker) == 1
      end, 10)
      vim.wait(5000, function()
        return #DB.global_data.responses >= 1
      end, 10)

      assert.is_same(1, vim.fn.filereadable(marker))
    end)
  end

  -- @scenario specs/behaviours/editor-config-requests.feature: environment_scope and default_env set request variable scope and the default environment
  it("uses the prod environment from the env file when default_env is prod", function()
    CONFIG.set { default_env = "prod" }
    write_lines(
      dir .. "/http-client.env.json",
      { vim.json.encode { dev = { host = "dev.example.com" }, prod = { host = "prod.example.com" } } }
    )
    request_buf({ "GET https://{{host}}/status" }, dir .. "/api/test.http")
    curl.stub { ["*"] = { body = "{}" } }

    run_and_wait(1)

    assert.is_same("https://prod.example.com/status", curl.requests[1])
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: vscode_rest_client_environmentvars reads variables from VS Code settings
  it("sends the request to the host that the VS Code settings file defines", function()
    CONFIG.set { vscode_rest_client_environmentvars = true }
    write_lines(
      dir .. "/.vscode/settings.json",
      { vim.json.encode { ["rest-client.environmentVariables"] = { ["$shared"] = { host = "example.test" } } } }
    )
    request_buf({ "GET https://{{host}}/status" }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_same("https://example.test/status", curl.requests[1])
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: variables_scope decides which requests see a variable set earlier
  it("lets the second request in the document read the value one", function()
    CONFIG.set { variables_scope = "document" }
    request_buf({
      "@token=one",
      "GET https://api.example.com/first",
      "###",
      "GET https://api.example.com/{{token}}",
    }, dir .. "/api/test.http")

    DB.set_current_buffer()
    kulala.run_all()
    vim.wait(5000, function()
      return curl.requests_no >= 2
    end, 10)

    assert.is_same("https://api.example.com/one", curl.requests[2])
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: custom_dynamic_variables adds a dollar variable you define
  it("sends the fixed text in the body in place of the custom dollar variable", function()
    CONFIG.set {
      custom_dynamic_variables = {
        ["$myValue"] = function()
          return "fixed-value"
        end,
      },
    }
    request_buf(
      { "POST https://example.com/echo", "Content-Type: text/plain", "", "{{$myValue}}" },
      dir .. "/api/test.http"
    )

    run_and_wait(1)

    assert.is_same("fixed-value", uploaded_body(sent[1]))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: certificates set the client certificate, key and CA file for a host
  it("sends the certificate, key and CA file flags for the configured host", function()
    CONFIG.set {
      certificates = {
        ["example.test"] = { cert = "/certs/client.pem", key = "/certs/client.key", cacert = "/certs/ca.pem" },
      },
    }
    request_buf({ "GET https://example.test/secure" }, dir .. "/api/test.http")

    run_and_wait(1)

    local cmd = sent[1]
    local function arg_after(name)
      for i, arg in ipairs(cmd) do
        if arg == name then return cmd[i + 1] end
      end
    end
    assert.is_same("/certs/client.pem", arg_after("--cert"))
    assert.is_same("/certs/client.key", arg_after("--key"))
    assert.is_same("/certs/ca.pem", arg_after("--cacert"))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: contenttypes sets the formatter used for a content type
  it("shows the JSON body through the formatter set for application/json", function()
    local formatter = write_tool(dir .. "/fake-jq", { "#!/bin/sh", "sed 's/^/>> /'" })
    CONFIG.set { contenttypes = { ["application/json"] = { formatter = { formatter, "." } } } }
    curl.stub {
      ["*"] = {
        headers = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n",
        body = '{"status": "ok"}',
      },
    }
    request_buf({ "GET https://api.example.com/status" }, dir .. "/api/test.http")

    run_and_wait(1)

    local lines = vim.api.nvim_buf_get_lines(h.get_kulala_buf(), 0, -1, false)
    assert.is_truthy(vim.iter(lines):any(function(line)
      return line:find('>> {"status": "ok"}', 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: format_json_on_redirect formats JSON written to a file
  it("writes the redirected JSON to the file with indentation", function()
    local target = dir .. "/out.json"
    CONFIG.set {
      format_json_on_redirect = true,
      contenttypes = { ["application/json"] = { formatter = { "python3", "-m", "json.tool", "--indent", "2" } } },
    }
    curl.stub { ["*"] = { body = '{"status": "ok"}' } }
    request_buf({ "GET https://api.example.com/status", ">> " .. target }, dir .. "/api/test.http")

    run_and_wait(1)
    vim.wait(5000, function()
      return read_text(target):find('\n  "status"', 1, true) ~= nil
    end, 10)

    assert.is_truthy(read_text(target):find('\n  "status": "ok"', 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: before_request can stop a request before it is sent
  it("does not send the request that before_request stops", function()
    CONFIG.set {
      before_request = function(request)
        return not request.url:find("/blocked", 1, true)
      end,
    }
    request_buf({ "GET https://api.example.com/blocked" }, dir .. "/api/blocked.http")

    DB.set_current_buffer()
    kulala.run()
    vim.wait(500)
    assert.is_same(0, curl.requests_no)

    -- the same run path sends a request that the function lets through
    CONFIG.set {
      before_request = function(request)
        return not request.url:find("/blocked", 1, true)
      end,
    }
    request_buf({ "GET https://api.example.com/open" }, dir .. "/api/open.http")
    run_and_wait(1)
    assert.is_same({ "https://api.example.com/open" }, curl.requests)
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: node_path_resolver sets NODE_PATH for JavaScript scripts
  it("runs the JavaScript pre-request script with the NODE_PATH the resolver returns", function()
    CONFIG.set {
      scripts = {
        node_path_resolver = function()
          return "/opt/lib/node"
        end,
      },
    }
    request_buf({
      "< {%",
      "  client.log(process.env.NODE_PATH);",
      "%}",
      "",
      "GET http://localhost:3001/status",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_truthy(last_response().script_pre_output:find("/opt/lib/node", 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: websocat_path and openssl_path choose the tool binaries
  it("opens the WebSocket connection with the websocat_path binary", function()
    local marker = dir .. "/websocat-ran"
    local tool = write_tool(dir .. "/custom-websocat", { "#!/bin/sh", 'touch "' .. marker .. '"', "sleep 1" })
    CONFIG.set { websocat_path = tool }
    request_buf({ "WS wss://echo.example.test" }, dir .. "/api/test.http")

    DB.set_current_buffer()
    kulala.run()
    vim.wait(5000, function()
      return vim.fn.filereadable(marker) == 1
    end, 10)
    vim.wait(1500) -- the fake tool sleeps for a second before it exits

    assert.is_same(1, vim.fn.filereadable(marker))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: websocat_path and openssl_path choose the tool binaries
  it("signs the JWT with the openssl_path binary", function()
    local marker = dir .. "/openssl-args"
    local tool = write_tool(dir .. "/custom-openssl", {
      "#!/bin/sh",
      'echo "$@" > "' .. marker .. '"',
      'while [ "$1" != "-out" ]; do shift; done',
      "shift",
      'echo signature > "$1"',
    })
    CONFIG.set { openssl_path = tool }
    local made = 0
    local saved_tmpname = CRYPTO.boundary.tmpname
    CRYPTO.boundary.tmpname = function()
      made = made + 1
      return dir .. "/sign-" .. made
    end

    local token = CRYPTO.jwt_encode({ alg = "RS256", typ = "JWT" }, { sub = "client" }, "unit-test-key")

    CRYPTO.boundary.tmpname = saved_tmpname
    assert.is_truthy(token)
    assert.is_truthy(read_text(marker):find("dgst", 1, true))
  end)
end)
