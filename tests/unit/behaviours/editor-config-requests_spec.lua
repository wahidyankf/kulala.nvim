-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local CRYPTO = require("kulala.cmd.crypto")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local INTERNAL = require("kulala.internal_processing")
local JS = require("kulala.parser.scripts.engines.javascript")
local LOGGER = require("kulala.logger")
local SHELL = require("kulala.cmd.shell_utils")
local UI = require("kulala.ui")
local WS = require("kulala.cmd.websocket")
local percent_decode = require("kulala.utils.uri").decode

-- Hermetic: the file system, the process runner, prompts, the environment and the clock are the unit doubles. A test
-- that needs a process boundary of its own (a formatter, node, openssl, websocat) doubles that boundary for the test.
-- The request, parser, curl-command, queue, formatter, script and logger code run unchanged.
local ROOT_DIR = "/ws/http"

-- The value of the flag that follows name in a sent command, or nil.
local function arg_after(cmd, name)
  for i, arg in ipairs(cmd) do
    if arg == name then return cmd[i + 1] end
  end
end

local function url_of(cmd)
  return percent_decode(D.url_of(cmd))
end

-- Whether any message the user saw contains text.
local function message_shown(text)
  for _, message in ipairs(D.messages) do
    if tostring(message):find(text, 1, true) ~= nil then return true end
  end
  return false
end

-- Sets a variable in buffer A through the prompt path, then runs a request in buffer B and returns the URL it sent.
local function url_from_other_buffer(scope)
  local buf_a = vim.api.nvim_create_buf(false, true)
  local buf_b = vim.api.nvim_create_buf(false, true)
  table.insert(D.bufs, buf_a)
  table.insert(D.bufs, buf_b)

  CONFIG.get().environment_scope = scope
  vim.api.nvim_set_current_buf(buf_a)
  DB.set_current_buffer(buf_a)

  D.answers["Enter value for variable [myvar]: "] = "abc"
  assert.is_true(INTERNAL.prompt_var("myvar"))

  local res = D.run({ "GET https://example.com/{{myvar}}" }, buf_b)
  return percent_decode(D.url_of(res.sent[1]))
end

describe("Request sending options", function()
  local snapshot, saved_js

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    saved_js = vim.deepcopy(JS.executables)
  end)

  after_each(function()
    JS.executables = saved_js
    snapshot:revert()
    D.reset()
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: curl_path and grpcurl_path choose the tool binary that runs requests
  it("runs a request with the binary named by curl_path", function()
    CONFIG.options.curl_path = "/opt/custom/curl-bin"

    local res = D.run { "GET https://api.example.com/status" }

    assert.is_same(1, #res.sent)
    assert.is_same("/opt/custom/curl-bin", res.sent[1][1])
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: curl_path and grpcurl_path choose the tool binary that runs requests
  it("runs a gRPC request with the binary named by grpcurl_path", function()
    CONFIG.options.grpcurl_path = "/opt/custom/grpcurl-bin"

    local res = D.run { "GRPC localhost:50051 list" }

    assert.is_same(1, #res.sent)
    assert.is_same("/opt/custom/grpcurl-bin", res.sent[1][1])
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: additional_curl_options adds its flags to every curl run
  it("adds the flag to both curl runs", function()
    CONFIG.options.additional_curl_options = { "--compressed" }

    local res = D.run { "GET https://api.example.com/one", "###", "GET https://api.example.com/two" }

    assert.is_same(2, #res.sent)
    for _, cmd in ipairs(res.sent) do
      assert.is_true(vim.tbl_contains(cmd, "--compressed"))
    end
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: environment_scope and default_env set request variable scope and the default environment
  it("keeps a variable inside its buffer when environment_scope is b", function()
    local url = url_from_other_buffer("b")

    assert.is_truthy(url:find("{{myvar}}", 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: environment_scope and default_env set request variable scope and the default environment
  it("shares a variable between buffers when environment_scope is g", function()
    local url = url_from_other_buffer("g")

    assert.is_same("https://example.com/abc", url)
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: environment_scope and default_env set request variable scope and the default environment
  it("uses the prod environment when default_env is prod and no environment is selected", function()
    CONFIG.options.default_env = "prod"
    D.files[ROOT_DIR .. "/http-client.env.json"] = vim.json.encode {
      dev = { host = "dev.example.com" },
      prod = { host = "prod.example.com" },
    }

    local res = D.run { "GET https://{{host}}/status" }

    assert.is_same("https://prod.example.com/status", url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: vscode_rest_client_environmentvars reads variables from VS Code settings
  it("sends the request to the host that the VS Code settings define", function()
    CONFIG.options.vscode_rest_client_environmentvars = true
    stub(FS, "find_file_in_parent_dirs", function(name)
      if name == ".vscode/settings.json" then return ROOT_DIR .. "/.vscode/settings.json" end
    end)
    D.files[ROOT_DIR .. "/.vscode/settings.json"] = vim.json.encode {
      ["rest-client.environmentVariables"] = { ["$shared"] = { host = "example.test" } },
    }

    local res = D.run { "GET https://{{host}}/status" }

    assert.is_same("https://example.test/status", url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: variables_scope decides which requests see a variable set earlier
  it("lets the second request read a variable that the first request set when variables_scope is document", function()
    CONFIG.options.variables_scope = "document"

    local res =
      D.run { "@token=one", "GET https://api.example.com/first", "###", "GET https://api.example.com/{{token}}" }

    assert.is_same("https://api.example.com/one", url_of(res.sent[2]))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: variables_scope decides which requests see a variable set earlier
  it("keeps the variable of the first request out of the second when variables_scope is request", function()
    CONFIG.options.variables_scope = "request"

    local res =
      D.run { "@token=one", "GET https://api.example.com/first", "###", "GET https://api.example.com/{{token}}" }

    local url = url_of(res.sent[2])
    assert.is_truthy(url:find("{{token}}", 1, true))
    assert.is_nil(url:find("one", 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: custom_dynamic_variables adds a dollar variable you define
  it("sends the text that the custom dollar variable returns in place of its name", function()
    CONFIG.options.custom_dynamic_variables = {
      ["$myValue"] = function()
        return "fixed-value"
      end,
    }

    local res = D.run { "POST https://api.example.com/echo", "Content-Type: text/plain", "", "{{$myValue}}" }

    assert.is_same("fixed-value", D.body_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: request_timeout ends a request that runs past the limit
  it("ends the request with a timeout error when it runs past request_timeout", function()
    CONFIG.options.request_timeout = 500
    local options
    stub(vim, "system", function(_, opts, on_exit)
      options = opts
      on_exit { code = 124, stdout = "", stderr = "", signal = 0 }
      return {}
    end)

    D.run { "GET https://api.example.com/slow" }

    local response = DB.global_data.responses[#DB.global_data.responses]
    assert.is_same(500, options.timeout)
    assert.is_same(124, response.code)
    assert.is_truthy(response.errors:find("Request timed out (500 ms)", 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: halt_on_error stops a request sequence at the first failure
  it("does not send the third request after the second one fails", function()
    CONFIG.options.halt_on_error = true
    D.replies["https://api.example.com/two"] = { stats = '{"response_code": 500}' }

    local res = D.run {
      "GET https://api.example.com/one",
      "###",
      "GET https://api.example.com/two",
      "###",
      "GET https://api.example.com/three",
    }

    local urls = vim.tbl_map(D.url_of, res.sent)
    assert.is_same({ "https://api.example.com/one", "https://api.example.com/two" }, urls)
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: certificates set the client certificate, key and CA file for a host
  it("presents the client certificate and key and trusts the CA file for the host", function()
    CONFIG.options.certificates = {
      ["example.test"] = { cert = "/certs/client.pem", key = "/certs/client.key", cacert = "/certs/ca.pem" },
    }

    local res = D.run { "GET https://example.test/secure" }

    assert.is_same("/certs/client.pem", arg_after(res.sent[1], "--cert"))
    assert.is_same("/certs/client.key", arg_after(res.sent[1], "--key"))
    assert.is_same("/certs/ca.pem", arg_after(res.sent[1], "--cacert"))
  end)

  for _, row in ipairs {
    { mode = "always", value = "a b", sent = "q=a%20b" },
    { mode = "skipencoded", value = "a%20b", sent = "q=a%20b" },
  } do
    -- @scenario specs/behaviours/editor-config-requests.feature: urlencode options control how query values are escaped
    it("sends the query value as " .. row.sent .. " when urlencode is " .. row.mode, function()
      CONFIG.options.urlencode = row.mode

      local res = D.run { "GET https://api.example.com/search?q=" .. row.value }

      assert.is_truthy(D.url_of(res.sent[1]):find(row.sent, 1, true))
    end)
  end

  -- @scenario specs/behaviours/editor-config-requests.feature: write_cookies saves response cookies to the cookie jar
  it("saves the response cookie session to the cookie jar", function()
    CONFIG.options.write_cookies = true
    D.replies["*"] = { cookies = "api.example.com\tFALSE\t/\tFALSE\t0\tsession\tabc\n" }

    local res = D.run { "GET https://api.example.com/login" }

    local jar = arg_after(res.sent[1], "--cookie-jar")
    assert.is_truthy(jar)
    assert.is_truthy(D.files[jar]:find("session\tabc", 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: contenttypes sets the formatter used for a content type
  it("shows the JSON body as the output of the formatter set for application/json", function()
    CONFIG.options.contenttypes["application/json"] = { ft = "json", formatter = { "jq", "." } }
    D.replies["*"] = {
      headers = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n",
      body = '{"status":"ok"}',
    }
    local formatter_cmd
    stub(SHELL, "run", function(cmd)
      formatter_cmd = cmd
      return { code = 0, stdout = '{\n  "status": "ok"\n}\n', stderr = "" }
    end)
    stub(vim.fn, "strftime", function()
      return "2023-11-14 22:13:20"
    end)

    D.run { "GET https://api.example.com/status" }
    DB.global_update().current_response_pos = #DB.global_update().responses
    UI.show_body()

    local shown = vim.api.nvim_buf_get_lines(vim.fn.bufnr(GLOBALS.UI_ID), 0, -1, false)
    assert.is_same({ "jq", "." }, formatter_cmd)
    assert.is_truthy(vim.tbl_contains(shown, '  "status": "ok"'))
    UI.close_kulala_buffer()
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: format_json_on_redirect formats JSON written to a file
  it("formats the JSON body with the JSON formatter when a redirect writes it to a file", function()
    CONFIG.options.format_json_on_redirect = true
    CONFIG.options.contenttypes["application/json"] = {
      ft = "json",
      formatter = { "python3", "-m", "json.tool", "--indent", "2" },
    }
    D.files[GLOBALS.BODY_FILE] = '{"status":"ok"}'
    stub(FS, "copy_file", function(source, destination)
      D.files[destination] = D.files[source]
      return true
    end)
    local shell_cmd
    stub(SHELL, "run", function(cmd)
      shell_cmd = cmd
    end)

    INTERNAL.redirect_response_body_to_file { { file = ROOT_DIR .. "/out.json", overwrite = false } }

    assert.is_same("sh", shell_cmd[1])
    assert.is_truthy(shell_cmd[3]:find("python3 -m json.tool --indent 2 '" .. GLOBALS.BODY_FILE .. "'", 1, true))
    assert.is_truthy(shell_cmd[3]:find("out.json'", 1, true))
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: before_request can stop a request before it is sent
  it("does not send a request that the before_request function returns false for", function()
    CONFIG.options.before_request = function(request)
      return not request.url:find("/blocked", 1, true)
    end

    local blocked = D.run { "GET https://api.example.com/blocked" }
    local open = D.run { "GET https://api.example.com/open" }

    assert.is_same(0, #blocked.sent)
    assert.is_same(1, #open.sent) -- the same run path sends a request that the function lets through
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: node_path_resolver sets NODE_PATH for JavaScript scripts
  it("runs the JavaScript script with NODE_PATH set to the folder the resolver returns", function()
    CONFIG.options.scripts.node_path_resolver = function()
      return "/opt/lib/node"
    end
    JS.executables.node = { exists = true, path = "/usr/bin/node" }
    JS.executables.pnpm = { exists = true, path = "/usr/bin/pnpm" }
    stub(JS, "install_dependencies", function()
      return true
    end)
    stub(FS, "read_file", function()
      return ""
    end)
    local spawned
    stub(vim, "system", function(cmd, opts)
      spawned = { cmd = cmd, opts = opts }
      return {
        wait = function()
          return { code = 0, stdout = "", stderr = "" }
        end,
      }
    end)

    JS.run("pre_request", { inline = { "client.log(process.env.NODE_PATH)" }, files = {}, priority = "inline" })

    assert.is_same("/usr/bin/node", spawned.cmd[1])
    assert.is_same("/opt/lib/node", spawned.opts.env.NODE_PATH)
  end)

  for _, row in ipairs {
    { level = 0, shown = false, text = "no notice is shown" },
    { level = 4, shown = true, text = "the debug notice is shown" },
  } do
    -- @scenario specs/behaviours/editor-config-requests.feature: The debug level decides which notices are shown
    it("shows a debug notice at debug " .. row.level .. " only when the level allows it", function()
      CONFIG.options.debug = row.level

      LOGGER.debug("kulala debug notice")

      assert.is_same(row.shown, message_shown("kulala debug notice"), row.text)
    end)
  end

  -- @scenario specs/behaviours/editor-config-requests.feature: websocat_path and openssl_path choose the tool binaries
  it("opens the WebSocket connection with the binary named by websocat_path", function()
    CONFIG.options.websocat_path = "/opt/custom/websocat-bin"
    local spawned
    stub(vim, "system", function(cmd)
      spawned = cmd
      return {
        pid = 1,
        write = function() end,
        kill = function() end,
        wait = function()
          return { code = 0, stdout = "", stderr = "" }
        end,
      }
    end)

    WS.connect({ url = "wss://echo.example.test", body_computed = "" }, { body = "" }, function() end)

    assert.is_same("/opt/custom/websocat-bin", spawned[1])
    WS.connection = nil
  end)

  -- @scenario specs/behaviours/editor-config-requests.feature: websocat_path and openssl_path choose the tool binaries
  it("signs the OAuth2 JWT with the binary named by openssl_path", function()
    CONFIG.options.openssl_path = "/opt/custom/openssl-bin"
    local files_made = 0
    stub(CRYPTO.boundary, "tmpname", function()
      files_made = files_made + 1
      return "/unit/tmp/unit-sign-" .. files_made
    end)
    stub(CRYPTO.boundary, "remove", function()
      return true
    end)
    local signed
    stub(CRYPTO.boundary, "execute", function(cmd)
      signed = cmd
      D.files[cmd:match("%-out (%S+)")] = "signature"
      return true
    end)

    local token = CRYPTO.jwt_encode({ alg = "RS256", typ = "JWT" }, { sub = "client" }, "unit-test-key")

    assert.is_truthy(signed:find("/opt/custom/openssl-bin dgst", 1, true))
    assert.is_truthy(token)
  end)
end)
