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

local function logged(text)
  ---@param line string
  return vim.iter(logs):any(function(line)
    return line:find(text, 1, true) ~= nil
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

describe("Client script API for output, globals and flow control (integration)", function()
  before_each(setup_each)
  after_each(teardown_each)

  -- @scenario specs/behaviours/script-client.feature: client.log prints its text to Script Output and as a notice
  it("client.log prints its text to Script Output and as a notice", function()
    open_doc {
      "GET https://api.example.com/log",
      "",
      "> {%",
      'client.log("hello");',
      "%}",
    }

    run(0, 1)

    assert.equal("hello\n", last_response().script_post_output)
    assert.is_true(logged("hello"))
  end)

  -- @scenario specs/behaviours/script-client.feature: Lua client.log prints inspected values, so a string is shown in quotes
  it("Lua client.log prints inspected values, so a string is shown in quotes", function()
    open_doc {
      "GET https://api.example.com/log",
      "",
      "> {%",
      "-- lua",
      'client.log("hello")',
      "client.log(42)",
      "%}",
    }

    run(0, 1)

    assert.equal('"hello"\n42\n', last_response().script_post_output)
    assert.is_true(logged('"hello"'))
  end)

  -- @scenario specs/behaviours/script-client.feature: client.global.set keeps a value for later requests
  it("client.global.set keeps a value for later requests", function()
    open_doc {
      "GET https://api.example.com/login",
      "",
      "> {%",
      'client.global.set("token", "abc");',
      "%}",
      "###",
      "GET https://api.example.com/next",
      "",
      "> {%",
      'client.log(client.global.get("token"));',
      "%}",
    }

    run(0, 2)

    assert.equal("abc\n", last_response().script_post_output)
    assert.equal("abc", FS.read_json(FS.get_global_scripts_variables_file_path()).token)
  end)

  -- @scenario specs/behaviours/script-client.feature: client.global clear, clearAll and isEmpty manage globals in JavaScript
  it("client.global clear, clearAll and isEmpty manage globals in JavaScript", function()
    open_doc {
      "GET https://api.example.com/set",
      "",
      "> {%",
      'client.global.set("a", "1");',
      'client.global.set("b", "2");',
      "%}",
      "###",
      "GET https://api.example.com/clear",
      "",
      "> {%",
      'client.global.clear("a");',
      "client.log(client.global.isEmpty());",
      "client.global.clearAll();",
      "client.log(client.global.isEmpty());",
      "%}",
    }

    run(0, 2)

    assert.equal("false\ntrue\n", last_response().script_post_output)
    assert.same({}, FS.read_json(FS.get_global_scripts_variables_file_path()))
  end)

  -- @scenario specs/behaviours/script-client.feature: Clearing globals removes exactly the globals the caller names
  it("Clearing globals removes exactly the globals the caller names", function()
    local cases = {
      { arg = "a", left = { "b", "c" } },
      { arg = { "a", "b" }, left = { "c" } },
      { arg = nil, left = {} },
    }

    for _, case in ipairs(cases) do
      FS.write_json(FS.get_global_scripts_variables_file_path(), { a = "1", b = "2", c = "3" })
      require("kulala").scripts_clear_global(case.arg)

      -- vim.json decodes an empty object with a marker key "_", which is not a global
      local still_set = {}
      for key in pairs(FS.read_json(FS.get_global_scripts_variables_file_path()) or {}) do
        if key ~= "_" then table.insert(still_set, key) end
      end
      table.sort(still_set)
      assert.same(case.left, still_set)
    end
  end)

  -- @scenario specs/behaviours/script-client.feature: client.exit ends the rest of a JavaScript script at once
  it("client.exit ends the rest of a JavaScript script at once", function()
    open_doc {
      "GET https://api.example.com/exit",
      "",
      "> {%",
      'client.log("before");',
      "client.exit();",
      'client.log("after");',
      "%}",
    }

    run(0, 1)

    local output = last_response().script_post_output
    assert.is_true(output:find("before", 1, true) ~= nil)
    assert.is_nil(output:find("after", 1, true))
  end)

  -- @scenario specs/behaviours/script-client.feature: client.responses by name gives the newest response saved under that name
  it("client.responses by name gives the newest response saved under that name", function()
    replies["https://api.example.com/login/1"] = { stats = '{"response_code": 200}' }
    replies["https://api.example.com/login/2"] = { stats = '{"response_code": 201}' }

    open_doc {
      "# @name login",
      "GET https://api.example.com/login/1",
      "###",
      "# @name login",
      "GET https://api.example.com/login/2",
      "###",
      "GET https://api.example.com/read",
      "",
      "> {%",
      "-- lua",
      'client.log(client.responses["login"].response_code)',
      "%}",
    }

    run(0, 3)

    assert.equal("201\n", last_response().script_post_output)
  end)

  -- @scenario specs/behaviours/script-client.feature: A Lua script reading a response name that was never sent gets nil
  it("A Lua script reading a response name that was never sent gets nil", function()
    open_doc {
      "GET https://api.example.com/read",
      "",
      "> {%",
      "-- lua",
      'client.log(client.responses["missing"])',
      "%}",
    }

    run(0, 1)

    assert.equal("nil\n", last_response().script_post_output)
  end)
end)
