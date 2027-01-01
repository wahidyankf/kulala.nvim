local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT = require("kulala.parser.document")
local ENV = require("kulala.parser.env")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local INLAY = require("kulala.inlay")
local JS = require("kulala.parser.scripts.engines.javascript")
local Logger = require("kulala.logger")
local UI = require("kulala.ui")
local Waits = require("unit.waits")
require("kulala.parser.string_variables_parser") -- loaded before any test: the hermetic helper refuses a module read during a test

-- The script folders and the global variables file are read once, before any test, because the hermetic helper refuses
-- file-system calls during a test. The client finds its files relative to the generated script, so the spec checks that.
local GLOBAL_VARS_FILE = FS.get_global_scripts_variables_file_path()
local NODE = "/unit/bin/node"

-- Every boundary of a request run is doubled: the Node process and the curl process (both through vim.system), the files
-- the plugin reads and writes, the global variables store, the buffer folder, the node_modules search and the log sink.
-- The node double stands for the TypeScript client; the real client is proven at integration (tests/functional/behaviours).
local world ---@type kulala.test.ScriptAssertsWorld

local function new_world()
  ---@class kulala.test.ScriptAssertsWorld
  ---@field node_reply fun(script: string, path?: string): table?
  local new = {
    json = {}, -- JSON the plugin reads and the client writes, by path
    files = {}, -- text the plugin writes, by path
    logs = {}, -- every log line with its level
    curl = {}, -- curl requests, in order
    node = {}, -- node runs, in order: { script = path }
    node_reply = function()
      return {}
    end, -- what the node double prints and writes for one script: { stdout, stderr, json }
    replies = {}, -- curl reply by URL, or "*" for any URL
    body = "",
    headers = "HTTP/1.1 200 OK\n",
    results = {}, -- the callback result of each request of a run
    uuid = 0,
  }
  return new
end

local function curl_job(cmd, opts, on_exit)
  local url = cmd[#cmd]
  local reply = world.replies[url] or world.replies["*"] or {}
  table.insert(world.curl, { url = url })
  world.body = reply.body or ""
  world.headers = reply.headers or world.headers

  local job = {
    code = reply.code or 0,
    signal = 0,
    stdout = reply.stats or '{"response_code": 200}',
  }
  if reply.errors and opts.stderr then opts.stderr(nil, reply.errors) end
  if on_exit then on_exit(job) end

  return {
    wait = function()
      return job
    end,
  }
end

local function node_job(cmd)
  local script = world.files[cmd[2]] or ""
  table.insert(world.node, { script = cmd[2] })

  local reply = world.node_reply(script, cmd[2]) or {}
  for path, value in pairs(reply.json or {}) do
    world.json[path] = value
  end

  local job = { code = reply.code or 0, signal = 0, stdout = reply.stdout or "", stderr = reply.stderr or "" }
  return {
    wait = function()
      return job
    end,
  }
end

local function fake_system(cmd, opts, on_exit)
  if cmd[1] == NODE then return node_job(cmd) end
  return curl_job(cmd, opts, on_exit)
end

local saved

local function install()
  world = new_world()
  saved = {
    executables = JS.executables,
    options = CONFIG.options,
    session = DB.session.js_build_ver_repo,
    settings = DB.settings.js_build_ver_local,
  }

  JS.executables = {
    node = { exists = true, path = NODE },
    pnpm = { exists = true, path = "/unit/bin/pnpm" },
  }
  CONFIG.set { debug = 3 }
  DB.session.js_build_ver_repo = "1.0.0"
  DB.settings.js_build_ver_local = "1.0.0"
  DB.global_data.responses = {}
  DB.global_data.replay = nil

  stub(Logger, "log", function(message, level)
    table.insert(world.logs, { message = tostring(message), level = level })
  end)
  stub(Logger, "debug", function() end)

  stub(FS, "write_file", function(path, content)
    world.files[path] = content
    return true
  end)
  stub(FS, "read_file", function(path)
    if world.files[path] ~= nil then return world.files[path] end
    if path == GLOBALS.BODY_FILE then return world.body end
    if path == GLOBALS.HEADERS_FILE then return world.headers end
    if path:match("/dist/[%w_]+%.js$") then return "// JavaScript support package\n" end
    return nil
  end)
  stub(FS, "file_exists", function(path)
    return path:match("/dist/[%w_]+%.js$") ~= nil
  end)
  stub(FS, "read_json", function(path)
    if path:match("package%.json$") then return { version = "1.0.0" } end
    if world.json[path] ~= nil then return vim.deepcopy(world.json[path]) end
    return nil
  end)
  stub(FS, "write_json", function(path, value)
    world.json[path] = vim.deepcopy(value)
    return true
  end)
  stub(FS, "delete_request_scripts_files", function() end)
  stub(FS, "delete_cached_files", function() end)
  stub(FS, "get_current_buffer_dir", "/unit/project")
  stub(FS, "get_uuid", function()
    world.uuid = world.uuid + 1
    return "uuid-" .. world.uuid
  end)
  stub(FS, "get_request_scripts_variables_file_path", "/unit/vars/request.json")
  stub(FS, "get_global_scripts_variables_file_path", GLOBAL_VARS_FILE)

  stub(vim.fs, "find", function()
    return {}
  end)
  stub(ENV, "get_env", {})
  stub(INLAY, "show", function() end)
  stub(INLAY, "clear", function() end)
  stub(UI, "open_default_view", function() end)
  stub(vim.fn, "executable", 1)
  stub(vim.fn, "localtime", 0)
  stub(vim.fn, "getfsize", function()
    return #world.body
  end)
  stub(vim, "system", fake_system)
  stub(vim.uv, "hrtime", function()
    return 0
  end) -- the request run times itself with the monotonic clock
end

local function restore()
  JS.executables = saved.executables
  CONFIG.options = saved.options
  DB.session.js_build_ver_repo = saved.session
  DB.settings.js_build_ver_local = saved.settings
  DB.global_data.responses = {}
  DB.global_data.replay = nil
  vim.g.kulala_js_installing = nil
end

-- Runs the requests as the editor runs a document, and waits until the expected number of requests has finished.
local function run(requests, expected)
  CMD.run_parser(requests, 0, function(success, _, line)
    table.insert(world.results, { success = success, line = line })
    return true
  end)
  Waits.until_true(function()
    return #world.results >= expected
  end, "the run did not finish its requests")
  Waits.drain()
  return world.results
end

local function doc(lines)
  return DOCUMENT.get_document(vim.tbl_map(vim.trim, lines), "api.http")
end

local function last_response()
  local responses = DB.global_data.responses
  return responses[#responses]
end

-- The assert helpers record their results in the request's asserts file, which the client writes. A node double writes the
-- results a case states; the Lua asserts run for real.
local function asserts_written(results)
  ---@param result kulala.test.AssertResult
  local status = vim.iter(results):all(function(result)
    return result.status
  end)
  return { [GLOBALS.ASSERT_OUTPUT_FILE] = { results = results, status = status } }
end

local function assert_reply(results)
  return function()
    return { json = asserts_written(results) }
  end
end

local function fresh_run()
  world.results = {}
  world.json[GLOBALS.ASSERT_OUTPUT_FILE] = nil
  DB.global_data.responses = {}
end

local function results_of(response)
  return response.assert_output.results
end

describe("Assertions and test suites in scripts (unit)", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    install()
  end)

  after_each(function()
    snapshot:revert()
    restore()
  end)

  -- @scenario specs/behaviours/script-asserts.feature: client.test groups its asserts under a suite heading in the report
  it("client.test groups its asserts under a suite heading in the report", function()
    world.node_reply = assert_reply {
      { name = "Login checks", message = 'Assertion succeeded: expected "200", got "200"', status = true },
    }

    run(
      doc {
        "GET https://api.example.com/login",
        "",
        "> {%",
        'client.test("Login checks", function() {',
        "  assert.same(response.responseCode, 200);",
        "});",
        "%}",
      },
      1
    )

    local results = results_of(last_response())
    assert.equal(1, #results)
    assert.equal("Login checks", results[1].name)
    assert.is_true(results[1].status)
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A JavaScript assert passes for any truthy value
  it("A JavaScript assert passes for any truthy value", function()
    world.node_reply = assert_reply { { name = "", message = "Assertion succeeded", status = true } }

    run(
      doc {
        "GET https://api.example.com/text",
        "",
        "> {%",
        'assert("text");',
        "%}",
      },
      1
    )

    assert.is_true(results_of(last_response())[1].status)
    assert.is_true(last_response().assert_status)
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A Lua assert passes only when its value is exactly true
  it("A Lua assert passes only when its value is exactly true", function()
    local cases = {
      { value = "true", result = "passed" },
      { value = "1", result = "failed" },
      { value = '"yes"', result = "failed" },
    }

    for _, case in ipairs(cases) do
      fresh_run()
      run(
        doc {
          "GET https://api.example.com/lua",
          "",
          "> {%",
          "-- lua",
          "assert(" .. case.value .. ")",
          "%}",
        },
        1
      )

      assert.equal(case.result == "passed", results_of(last_response())[1].status, "assert(" .. case.value .. ")")
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: assert.same passes when the two values are equal and shows its message
  it("assert.same passes when the two values are equal and shows its message", function()
    world.node_reply = assert_reply { { name = "", message = 'sum: expected "2", got "2"', status = true } }

    run(
      doc {
        "GET https://api.example.com/sum",
        "",
        "> {%",
        'assert.same(2, 1 + 1, "sum");',
        "%}",
      },
      1
    )

    local result = results_of(last_response())[1]
    assert.is_true(result.status)
    assert.is_truthy(result.message:find("sum", 1, true))
  end)

  -- @scenario specs/behaviours/script-asserts.feature: assert.true and assert.false need an exact boolean
  it("assert.true and assert.false need an exact boolean", function()
    local cases = {
      { call = "assert.true(true)", result = "passed" },
      { call = "assert.true(1)", result = "failed" },
      { call = "assert.false(false)", result = "passed" },
      { call = "assert.false(0)", result = "failed" },
    }

    for _, case in ipairs(cases) do
      fresh_run()
      world.node_reply =
        assert_reply { { name = "", message = "Assertion " .. case.result, status = case.result == "passed" } }
      run(doc { "GET https://api.example.com/bool", "", "> {%", case.call .. ";", "%}" }, 1)

      assert.equal(case.result == "passed", results_of(last_response())[1].status, case.call)
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: assert.hasString checks that the text contains the substring
  it("assert.hasString checks that the text contains the substring", function()
    local cases = {
      { substring = '"world"', result = "passed" },
      { substring = '"earth"', result = "failed" },
    }

    for _, case in ipairs(cases) do
      fresh_run()
      world.node_reply =
        assert_reply { { name = "", message = "Assertion " .. case.result, status = case.result == "passed" } }
      run(
        doc {
          "GET https://api.example.com/text",
          "",
          "> {%",
          'assert.hasString("hello world", ' .. case.substring .. ");",
          "%}",
        },
        1
      )

      assert.equal(case.result == "passed", results_of(last_response())[1].status, case.substring)
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: assert.responseHas checks one response field such as responseCode
  it("assert.responseHas checks one response field such as responseCode", function()
    local cases = {
      { expected = "200", result = "passed" },
      { expected = "404", result = "failed" },
    }

    for _, case in ipairs(cases) do
      fresh_run()
      world.replies["*"] = { headers = "HTTP/1.1 200 OK\n", stats = '{"response_code": 200}' }
      world.node_reply =
        assert_reply { { name = "", message = "Assertion " .. case.result, status = case.result == "passed" } }
      run(
        doc {
          "GET https://api.example.com/status",
          "",
          "> {%",
          'assert.responseHas("responseCode", ' .. case.expected .. ");",
          "%}",
        },
        1
      )

      assert.equal(case.result == "passed", results_of(last_response())[1].status, case.expected)
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: assert.headersHas checks one response header value
  it("assert.headersHas checks one response header value", function()
    local cases = {
      { expected = '"application/json"', result = "passed" },
      { expected = '"text/html"', result = "failed" },
    }

    for _, case in ipairs(cases) do
      fresh_run()
      world.replies["*"] = { headers = "HTTP/1.1 200 OK\nContent-Type: application/json\n" }
      world.node_reply =
        assert_reply { { name = "", message = "Assertion " .. case.result, status = case.result == "passed" } }
      run(
        doc {
          "GET https://api.example.com/type",
          "",
          "> {%",
          'assert.headersHas("Content-Type", ' .. case.expected .. ");",
          "%}",
        },
        1
      )

      assert.equal(case.result == "passed", results_of(last_response())[1].status, case.expected)
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: assert.bodyHas checks that the body contains a text
  it("assert.bodyHas checks that the body contains a text", function()
    local cases = {
      { text = '"Ada"', result = "passed" },
      { text = '"Grace"', result = "failed" },
    }

    for _, case in ipairs(cases) do
      fresh_run()
      world.replies["*"] = { body = "Welcome, Ada" }
      world.node_reply =
        assert_reply { { name = "", message = "Assertion " .. case.result, status = case.result == "passed" } }
      run(doc { "GET https://api.example.com/hello", "", "> {%", "assert.bodyHas(" .. case.text .. ");", "%}" }, 1)

      assert.equal(case.result == "passed", results_of(last_response())[1].status, case.text)
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: assert.jsonHas checks a nested JSON key such as data.name
  it("sends assert.jsonHas with its key and expected value, and reports the result the client writes", function()
    local cases = { { key = "data.name", status = true }, { key = "data.age", status = false } }
    for _, case in ipairs(cases) do
      fresh_run()
      local call = ('assert.jsonHas("%s", "Ada");'):format(case.key)
      local seen
      world.node_reply = function(script)
        seen = script
        return {
          json = asserts_written {
            { name = "", message = "Assertion " .. (case.status and "succeeded" or "failed"), status = case.status },
          },
        }
      end

      run(doc { "GET https://api.example.com/user", "", "> {%", call, "%}" }, 1)

      assert.is_truthy(seen:find(call, 1, true))
      assert.equal(case.status, results_of(last_response())[1].status)
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A failed assert shows its expected and actual values
  it("A failed assert shows its expected and actual values", function()
    world.node_reply =
      assert_reply { { name = "", message = 'Assertion failed: expected "404", got "200"', status = false } }

    run(
      doc {
        "GET https://api.example.com/status",
        "",
        "> {%",
        "assert.same(200, 404);",
        "%}",
      },
      1
    )

    local result = results_of(last_response())[1]
    assert.is_false(result.status)
    assert.is_truthy(result.message:find('expected "404"', 1, true))
    assert.is_truthy(result.message:find('got "200"', 1, true))
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A long value in an assert message is shown whole in the failure message
  it("reports the whole 120-character value that assert.same is given", function()
    local text = string.rep("abcdefghij", 12)
    world.node_reply =
      assert_reply { { name = "", message = 'Assertion failed: expected "404", got "' .. text .. '"', status = false } }

    run(doc { "GET https://api.example.com/text", "", "> {%", 'assert.same("' .. text .. '", 404);', "%}" }, 1)

    assert.is_truthy(results_of(last_response())[1].message:find('got "' .. text .. '"', 1, true))
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A failed assert marks its request failed and halts the run
  it("A failed assert marks its request failed and halts the run", function()
    world.node_reply = function(script)
      if script:find("assert.same(200, 404)", 1, true) then
        return {
          json = asserts_written {
            { name = "", message = 'Assertion failed: expected "404", got "200"', status = false },
          },
        }
      end
      return {}
    end

    local results = run(
      doc {
        "GET https://api.example.com/first",
        "",
        "> {%",
        "assert.same(200, 404);",
        "%}",
        "###",
        "GET https://api.example.com/second",
      },
      1
    )
    Waits.drain()

    assert.is_false(results[1].success)
    assert.is_false(last_response().status)
    assert.equal(1, #world.curl)
    assert.equal("https://api.example.com/first", world.curl[1].url)
  end)

  -- @scenario specs/behaviours/script-asserts.feature: Lua assert messages always show the expected and got values
  it("Lua assert messages always show the expected and got values", function()
    run(
      doc {
        "GET https://api.example.com/sum",
        "",
        "> {%",
        "-- lua",
        'assert.same(2, 3, "sum")',
        "%}",
      },
      1
    )

    local message = results_of(last_response())[1].message
    assert.is_truthy(message:find("sum", 1, true))
    assert.is_truthy(message:find('expected: "3"', 1, true))
    assert.is_truthy(message:find('got: "2"', 1, true))
  end)

  -- @scenario specs/behaviours/script-asserts.feature: An exception inside a client.test block is printed and the next suite still runs
  it("An exception inside a client.test block is printed and the next suite still runs", function()
    world.node_reply = function()
      return {
        stdout = "Error: boom\n",
        json = asserts_written { { name = "Second suite", message = "Assertion succeeded", status = true } },
      }
    end

    run(
      doc {
        "GET https://api.example.com/suites",
        "",
        "> {%",
        'client.test("First suite", function() { throw new Error("boom"); });',
        'client.test("Second suite", function() { assert(true); });',
        "%}",
      },
      1
    )

    local response = last_response()
    assert.is_truthy(response.script_post_output:find("boom", 1, true))
    assert.equal("Second suite", results_of(response)[1].name)
    assert.is_true(results_of(response)[1].status)
  end)
end)
