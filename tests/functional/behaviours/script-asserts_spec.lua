local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local JS = require("kulala.parser.scripts.engines.javascript")
local h = require("test_helper")
local replace = require("test_helper.replace").replace

-- Integration doubles: only the curl process is replaced. It writes the reply the case chose to the headers and body files
-- the plugin reads. Node runs for real against the built support package, and files, buffers and the Lua engine are real.
local real_system = vim.system
local real_print = vim.print
local sent, replies, logs, dir

local function stub_curl()
  replace(vim, "system", function(cmd, opts, on_exit)
    if cmd[1] == JS.executables.node.path then return real_system(cmd, opts, on_exit) end

    local url = cmd[#cmd]
    local reply = replies[url] or replies["*"] or {}
    table.insert(sent, { cmd = cmd, url = url })
    FS.write_file(GLOBALS.HEADERS_FILE, reply.headers or "HTTP/1.1 200 OK\n")
    FS.write_file(GLOBALS.BODY_FILE, reply.body or "")

    local result = { code = 0, signal = 0, stdout = reply.stats or '{"response_code": 200}', stderr = "" }
    if on_exit then on_exit(result) end
    return {
      wait = function()
        return result
      end,
      kill = function() end,
    }
  end)
end

local function capture_logs()
  replace(vim, "print", function(...)
    table.insert(logs, table.concat(vim.tbl_map(tostring, { ... }), " "))
  end)
end

-- Runs the requests of the current buffer (line_nr 0 for all of them) and waits until the expected number have finished.
local function run(line_nr, expected)
  local finished = {}
  CMD.run_parser(nil, line_nr, function(success)
    table.insert(finished, success)
    return true
  end)
  vim.wait(5000, function()
    return #finished >= expected
  end, 10)
  vim.wait(50)
  return finished
end

local function open_doc(lines, name)
  return h.create_buf(lines, dir .. "/" .. (name or "main") .. ".http")
end

local function last_response()
  local responses = DB.global_data.responses
  return responses[#responses]
end

local function sent_urls()
  return vim.tbl_map(function(item)
    return item.url
  end, sent)
end

local function setup_each()
  dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  sent, replies, logs = {}, {}, {}
  DB.global_data.responses = {}
  DB.global_data.previous_response_pos = 0
  FS.delete_file(GLOBALS.ASSERT_OUTPUT_FILE)
  FS.delete_file(FS.get_global_scripts_variables_file_path())
  stub_curl()
  capture_logs()
  CONFIG.set { debug = 3 }
end

local function teardown_each()
  h.delete_all_bufs()
  vim.system = real_system
  vim.print = real_print
  DB.global_data.responses = {}
  DB.global_data.previous_response_pos = 0
  FS.delete_file(GLOBALS.ASSERT_OUTPUT_FILE)
  FS.delete_file(FS.get_global_scripts_variables_file_path())
  vim.fn.delete(dir, "rf")
end

local function fresh_row()
  h.delete_all_bufs()
  DB.global_data.responses = {}
  DB.global_data.previous_response_pos = 0
  FS.delete_file(GLOBALS.ASSERT_OUTPUT_FILE)
  sent = {}
end

local function results_of(response)
  return response.assert_output.results
end

-- The report buffer as the user reads it, after the run.
local function report_lines()
  require("kulala.ui").show_report()
  return vim.api.nvim_buf_get_lines(h.get_kulala_buf(), 0, -1, false)
end

describe("Assertions and test suites in scripts (integration)", function()
  before_each(setup_each)
  after_each(teardown_each)

  -- @scenario specs/behaviours/script-asserts.feature: client.test groups its asserts under a suite heading in the report
  it("client.test groups its asserts under a suite heading in the report", function()
    open_doc {
      "GET https://api.example.com/login",
      "",
      "> {%",
      'client.test("Login checks", function() {',
      "  assert.same(response.responseCode, 200);",
      "});",
      "%}",
    }

    run(0, 1)

    local lines = report_lines()
    local heading
    for i, line in ipairs(lines) do
      if line:find("Login checks:", 1, true) then heading = i end
    end

    assert.is_truthy(heading)
    assert.is_truthy(lines[heading + 1]:find("Assertion succeeded", 1, true))
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A JavaScript assert passes for any truthy value
  it("A JavaScript assert passes for any truthy value", function()
    open_doc {
      "GET https://api.example.com/text",
      "",
      "> {%",
      'assert("text");',
      "%}",
    }

    run(0, 1)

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
      fresh_row()
      open_doc {
        "GET https://api.example.com/lua",
        "",
        "> {%",
        "-- lua",
        "assert(" .. case.value .. ")",
        "%}",
      }

      run(0, 1)

      assert.equal(case.result == "passed", results_of(last_response())[1].status, case.value)
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: assert.same passes when the two values are equal and shows its message
  it("assert.same passes when the two values are equal and shows its message", function()
    open_doc {
      "GET https://api.example.com/sum",
      "",
      "> {%",
      'assert.same(2, 1 + 1, "sum");',
      "%}",
    }

    run(0, 1)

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
      fresh_row()
      open_doc { "GET https://api.example.com/bool", "", "> {%", case.call .. ";", "%}" }

      run(0, 1)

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
      fresh_row()
      open_doc {
        "GET https://api.example.com/text",
        "",
        "> {%",
        'assert.hasString("hello world", ' .. case.substring .. ");",
        "%}",
      }

      run(0, 1)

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
      fresh_row()
      replies["*"] = { headers = "HTTP/1.1 200 OK\n", stats = '{"response_code": 200}' }
      open_doc {
        "GET https://api.example.com/status",
        "",
        "> {%",
        'assert.responseHas("responseCode", ' .. case.expected .. ");",
        "%}",
      }

      run(0, 1)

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
      fresh_row()
      replies["*"] = { headers = "HTTP/1.1 200 OK\nContent-Type: application/json\n" }
      open_doc {
        "GET https://api.example.com/type",
        "",
        "> {%",
        'assert.headersHas("Content-Type", ' .. case.expected .. ");",
        "%}",
      }

      run(0, 1)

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
      fresh_row()
      replies["*"] = { body = "Welcome, Ada" }
      open_doc { "GET https://api.example.com/hello", "", "> {%", "assert.bodyHas(" .. case.text .. ");", "%}" }

      run(0, 1)

      assert.equal(case.result == "passed", results_of(last_response())[1].status, case.text)
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: assert.jsonHas checks a nested JSON key such as data.name
  it("assert.jsonHas checks a nested JSON key such as data.name", function()
    local cases = { { key = "data.name", status = true }, { key = "data.age", status = false } }
    for _, case in ipairs(cases) do
      fresh_row()
      replies["*"] = { headers = "HTTP/1.1 200 OK\nContent-Type: application/json\n", body = '{"data":{"name":"Ada"}}' }
      open_doc {
        "GET https://api.example.com/user",
        "",
        "> {%",
        ('assert.jsonHas("%s", "Ada");'):format(case.key),
        "%}",
      }

      run(0, 1)

      local result = results_of(last_response())[1]
      assert.equal(case.status, result.status)
      assert.is_truthy(result.message:find('expected "Ada"', 1, true))
      assert.is_truthy(table.concat(report_lines(), "\n"):find('expected "Ada"', 1, true))
    end
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A failed assert shows its expected and actual values
  it("A failed assert shows its expected and actual values", function()
    open_doc {
      "GET https://api.example.com/status",
      "",
      "> {%",
      "assert.same(200, 404);",
      "%}",
    }

    run(0, 1)

    local result = results_of(last_response())[1]
    assert.is_false(result.status)
    assert.is_truthy(result.message:find('expected "404"', 1, true))
    assert.is_truthy(result.message:find('got "200"', 1, true))

    local text = table.concat(report_lines(), "\n")
    assert.is_truthy(text:find('expected "404", got "200"', 1, true))
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A long value in an assert message is shown whole in the failure message
  it("A long value in an assert message is shown whole in the failure message", function()
    local text = string.rep("abcdefghij", 12)
    open_doc {
      "GET https://api.example.com/text",
      "",
      "> {%",
      'assert.same("' .. text .. '", 404);',
      "%}",
    }

    run(0, 1)

    local result = results_of(last_response())[1]
    assert.is_false(result.status)
    assert.is_truthy(result.message:find('got "' .. text .. '"', 1, true))
    assert.is_truthy(table.concat(report_lines(), "\n"):find(text, 1, true))
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A failed assert marks its request failed and halts the run
  it("A failed assert marks its request failed and halts the run", function()
    local path = dir .. "/two.http"
    vim.fn.writefile({
      "GET https://api.example.com/first",
      "",
      "> {%",
      "assert.same(200, 404);",
      "%}",
      "###",
      "GET https://api.example.com/second",
    }, path)
    vim.cmd.edit(path)

    local finished = run(0, 1)
    vim.wait(100)

    assert.is_false(finished[1])
    assert.is_false(last_response().status)
    assert.same({ "https://api.example.com/first" }, sent_urls())
  end)

  -- @scenario specs/behaviours/script-asserts.feature: Lua assert messages always show the expected and got values
  it("Lua assert messages always show the expected and got values", function()
    open_doc {
      "GET https://api.example.com/sum",
      "",
      "> {%",
      "-- lua",
      'assert.same(2, 3, "sum")',
      "%}",
    }

    run(0, 1)

    local message = results_of(last_response())[1].message
    assert.is_truthy(message:find("sum", 1, true))
    assert.is_truthy(message:find('expected: "3"', 1, true))
    assert.is_truthy(message:find('got: "2"', 1, true))
  end)

  -- @scenario specs/behaviours/script-asserts.feature: An exception inside a client.test block is printed and the next suite still runs
  it("An exception inside a client.test block is printed and the next suite still runs", function()
    open_doc {
      "GET https://api.example.com/suites",
      "",
      "> {%",
      'client.test("First suite", function() { throw new Error("boom"); });',
      'client.test("Second suite", function() { assert(true); });',
      "%}",
    }

    run(0, 1)

    local response = last_response()
    assert.is_truthy(response.script_post_output:find("boom", 1, true))
    assert.equal("Second suite", results_of(response)[1].name)
    assert.is_true(results_of(response)[1].status)
  end)
end)
