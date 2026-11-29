-- Unit binding for script-response.feature.
-- Behaviour unit specs. Hermetic: every boundary is a double for one test (see tests/unit/README.md).
-- The Node process is the boundary the response object crosses that a unit test cannot run. This spec doubles it: the
-- double stands for the script runtime and prints what the script logs. The spec asserts the response files the plugin
-- hands to the runtime, and the output the plugin shows. The real runtime is proven at the integration level, in
-- tests/functional/behaviours/script-response_spec.lua.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local JS = require("kulala.parser.scripts.engines.javascript")

local NODE, NPM = "/unit/bin/node", "/unit/bin/npm"
local CACHE_DIR = GLOBALS.BODY_FILE:match("^(.*)/[^/]+$") -- the plugin's cache folder, read once at load
local URL = "https://api.example.com/item"

-- The support packages the engine builds and runs. The double answers for them by file name.
local PRE_BASE_TEXT, POST_BASE_TEXT = "// pre-request support\n", "// post-request support\n"

-- The doubles of the current test. after_each puts each back, in reverse order.
local reverts = {}
local curl_system -- the curl double that doubles.lua installs, kept to serve every other command
local node = {}

local function swap(owner, key, replacement)
  reverts[#reverts + 1] = stub(owner, key, replacement)
end

-- The server's answer to the request: its status line and headers, its body and its status code.
local function serve(headers, body, status)
  D.replies[URL] = {
    headers = headers,
    body = body,
    code = 0,
    stats = ('{ "response_code": %d }'):format(status or 200),
  }
end

-- The script's lines, one document line each.
local function script_lines(script)
  return vim.split(script, "\n", { plain = true })
end

-- Runs the document and returns the response the plugin saved. A run that saves none names what the plugin logged.
local function saved_response(lines)
  D.run(lines)
  local logged = table.concat(D.messages, " | ")
  assert(not logged:find("Errors", 1, true), "the run logged an error: " .. logged)
  local response = DB.global_data.responses[#DB.global_data.responses]
  assert(response, "no response was saved")
  return response
end

-- One request with a post-request script; returns the response the plugin saved.
local function run_post_script(script)
  local lines = { "GET " .. URL, "", "> {%" }
  vim.list_extend(lines, script_lines(script))
  vim.list_extend(lines, { "%}" })
  return saved_response(lines)
end

-- One request with a pre-request script; returns the response the plugin saved.
local function run_pre_script(script)
  local lines = { "< {%" }
  vim.list_extend(lines, script_lines(script))
  vim.list_extend(lines, { "%}", "", "GET " .. URL })
  return saved_response(lines)
end

-- The output of the script run that ran last, as the plugin printed it.
local function output_of(response, kind)
  return vim.trim(kind == "pre" and response.script_pre_output or response.script_post_output)
end

describe("script response object", function()
  local saved_js_build, saved_local_build, saved_executables

  before_each(function()
    D.install()
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
    DB.global_data.responses = {}
    DB.global_data.previous_response_pos = 0
    node.runs, node.stdout = {}, ""

    saved_js_build, saved_local_build = DB.session.js_build_ver_repo, DB.settings.js_build_ver_local
    DB.session.js_build_ver_repo, DB.settings.js_build_ver_local = "1.0.0", "1.0.0"

    swap(FS, "file_exists", function(path)
      return path:match("/dist/pre_request%.js$") ~= nil
        or path:match("/dist/post_request%.js$") ~= nil
        or D.files[path] ~= nil
    end)
    swap(FS, "read_file", function(path)
      if path:match("/dist/pre_request%.js$") then return PRE_BASE_TEXT end
      if path:match("/dist/post_request%.js$") then return POST_BASE_TEXT end
      return D.files[path]
    end)
    curl_system = vim.system

    saved_executables = JS.executables
    JS.executables = {
      node = { exists = true, path = NODE },
      npm = { exists = true, path = NPM },
    }
    -- A failure reported by the plugin would open a bug report; the double records it instead.
    swap(require("kulala.logger.bug_report"), "generate_bug_report", function(message)
      table.insert(D.messages, "bug report: " .. tostring(message))
    end)
    swap(FS, "get_uuid", function()
      return "uuid-1"
    end)
    swap(FS, "get_plugin_tmp_dir", function()
      return CACHE_DIR
    end)
    swap(FS, "get_global_scripts_variables_file_path", function()
      return "/unit/vars/global.json"
    end)
    swap(FS, "get_request_scripts_variables_file_path", function()
      return "/unit/vars/request.json"
    end)
    swap(vim.fs, "find", function()
      return {}
    end)
    stub(vim.fn, "strftime", function()
      return "2023-11-14 22:13:20"
    end)

    -- Node runs the script the plugin wrote. The double records the files the script reads, then prints node.stdout.
    swap(vim, "system", function(cmd, opts, on_exit)
      if cmd[1] ~= NODE then return curl_system(cmd, opts, on_exit) end

      local script = cmd[2]
      table.insert(node.runs, {
        script = D.files[script] or "",
        headers = D.files[GLOBALS.HEADERS_FILE] or "",
        body = D.files[GLOBALS.BODY_FILE] or "",
      })
      local job = { code = 0, signal = 0, stdout = node.stdout, stderr = "" }
      if on_exit then on_exit(job) end
      return {
        wait = function()
          return job
        end,
      }
    end)
  end)

  after_each(function()
    for i = #reverts, 1, -1 do
      reverts[i]:revert()
    end
    reverts = {}
    JS.executables = saved_executables
    DB.session.js_build_ver_repo, DB.settings.js_build_ver_local = saved_js_build, saved_local_build
    D.reset()
  end)

  -- @scenario specs/behaviours/script-response.feature: response.responseCode and response.status both give the HTTP status code
  it("the script logs 201 for both response.responseCode and response.status", function()
    serve("HTTP/1.1 201 Created\nContent-Type: application/json\n\n", '{"ok":true}', 201)
    node.stdout = "201\n201\n"

    local response = run_post_script("  client.log(response.responseCode);\n  client.log(response.status);")

    assert.is_truthy(node.runs[1].headers:find("HTTP/1.1 201", 1, true))
    assert.are.equal("201\n201", output_of(response))
  end)

  -- @scenario specs/behaviours/script-response.feature: response.body is a parsed object for JSON and the raw text otherwise
  it("the script logs the name from a JSON body", function()
    serve("HTTP/1.1 200 OK\n\n", '{"name":"Ada"}')
    node.stdout = "Ada\n"

    local response = run_post_script("  client.log(response.body.name);")

    assert.are.equal('{"name":"Ada"}', node.runs[1].body)
    assert.are.equal("Ada", output_of(response))
  end)

  -- @scenario specs/behaviours/script-response.feature: response.body is a parsed object for JSON and the raw text otherwise
  it("the script logs the raw text of a body that is not JSON", function()
    serve("HTTP/1.1 200 OK\n\n", "hello")
    node.stdout = "hello\n"

    local response = run_post_script("  client.log(response.body);")

    assert.are.equal("hello", node.runs[1].body)
    assert.are.equal("hello", output_of(response))
  end)

  -- @scenario specs/behaviours/script-response.feature: response.headers.valueOf returns the first value or null
  it("the script logs 5 for X-Rate and null for a missing header", function()
    serve("HTTP/1.1 200 OK\nX-Rate: 5\n\n", "{}")
    node.stdout = "5\nnull\n"

    local response = run_post_script([[  client.log(response.headers.valueOf("X-Rate"));
  client.log(response.headers.valueOf("X-Missing"));]])

    assert.is_truthy(node.runs[1].headers:find("X-Rate: 5", 1, true))
    assert.are.equal("5\nnull", output_of(response))
  end)

  -- @scenario specs/behaviours/script-response.feature: response.headers.valuesOf returns every value of a repeated header
  it("the script logs both Set-Cookie values of a repeated header", function()
    serve("HTTP/1.1 200 OK\nSet-Cookie: a=1\nSet-Cookie: b=2\n\n", "{}")
    node.stdout = "a=1\nb=2\n"

    local response = run_post_script('  client.log(response.headers.valuesOf("Set-Cookie"));')

    assert.is_truthy(node.runs[1].headers:find("Set-Cookie: a=1", 1, true))
    assert.is_truthy(node.runs[1].headers:find("Set-Cookie: b=2", 1, true))
    local shown = output_of(response)
    assert.is_truthy(shown:find("a=1", 1, true))
    assert.is_truthy(shown:find("b=2", 1, true))
  end)

  -- @scenario specs/behaviours/script-response.feature: Header lookups in scripts are case-sensitive
  it("a lookup of content-type gives null while Content-Type gives the value", function()
    serve("HTTP/1.1 200 OK\nContent-Type: application/json\n\n", "{}")
    node.stdout = "null\napplication/json\n"

    local response = run_post_script([[  client.log(response.headers.valueOf("content-type"));
  client.log(response.headers.valueOf("Content-Type"));]])

    -- The header reaches the script with its name exactly as the server sent it.
    assert.is_truthy(node.runs[1].headers:find("Content-Type: application/json", 1, true))
    assert.is_nil(node.runs[1].headers:find("content-type", 1, true))
    assert.are.equal("null\napplication/json", output_of(response))
  end)

  -- @scenario specs/behaviours/script-response.feature: A pre-request JavaScript script has no response or assert objects
  it("a pre-request script logs undefined for response and assert", function()
    node.stdout = "undefined\nundefined\n"

    local response = run_pre_script("  client.log(typeof response);\n  client.log(typeof assert);")

    -- The runtime is built from the pre-request support package, not the post-request one.
    assert.is_truthy(node.runs[1].script:find("// pre-request support", 1, true))
    assert.is_nil(node.runs[1].script:find("// post-request support", 1, true))
    assert.are.equal("undefined\nundefined", output_of(response, "pre"))
  end)
end)
