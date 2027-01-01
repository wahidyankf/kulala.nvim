local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local h = require("test_helper")
local replace = require("test_helper.replace").replace

-- Integration doubles: curl (the process boundary) is replaced; files, buffers and the Lua script engine are real.
local sent = {}
local real_system = vim.system
local real_print = vim.print
local real_confirm = vim.fn.confirm
local logs = {}
local dir

local function stub_curl()
  replace(vim, "system", function(cmd, _, on_exit)
    sent[#sent + 1] = { cmd = cmd, at = vim.uv.hrtime() }
    local result = { code = 0, signal = 0, stdout = '{"response_code": 200}', stderr = "" }
    if on_exit then on_exit(result) end
    return {
      wait = function()
        return result
      end,
      kill = function() end,
    }
  end)
end

-- Opens a real buffer named inside the temporary directory, so relative import and run paths resolve on disk.

local function capture_logs()
  logs = {}
  replace(vim, "print", function(...)
    logs[#logs + 1] = table.concat(vim.tbl_map(tostring, { ... }), " ")
  end)
end

local function logged(text)
  ---@param line string
  return vim.iter(logs):any(function(line)
    return line:find(text, 1, true) ~= nil
  end)
end

local function setup_each()
  -- Drain callbacks a previous test left on the loop, so they cannot reach this test's send list.
  vim.wait(50)
  dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  sent = {}
  stub_curl()
  CONFIG.set { debug = 3 }
end

local function teardown_each()
  CMD.queue:reset()
  vim.wait(100)
  h.delete_all_bufs()
  vim.system = real_system
  vim.print = real_print
  vim.fn.confirm = real_confirm
  CONFIG.set { debug = 3 }
  DB.global_data.replay = nil
  require("kulala.utils.fs").delete_file(require("kulala.utils.fs").get_global_scripts_variables_file_path())
  vim.fn.delete(dir, "rf")
end

describe("HTTP curl import (integration)", function()
  before_each(function()
    setup_each()
    capture_logs()
  end)
  after_each(teardown_each)

  -- Puts the text in the + register, pastes it into an empty buffer with Paste from curl, and returns the lines.
  local function paste(text)
    vim.fn.setreg("+", text)
    h.create_buf({}, nil)
    require("kulala").from_curl()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end

  -- @scenario specs/behaviours/http-curl-import.feature: Text that does not start with curl is not turned into a request
  it("writes no request line and logs a parse failure when the pasted text does not start with curl", function()
    local lines = paste("wget https://api.example.com/status")

    assert.is_same({ "" }, lines)
    assert.is_true(logged("Failed to parse curl command"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: A curl -X option sets the request method
  it("writes the request line PATCH https://api.example.com/items/1 for curl -X PATCH", function()
    local lines = paste("curl -X PATCH https://api.example.com/items/1")

    assert.is_true(vim.tbl_contains(lines, "PATCH https://api.example.com/items/1"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Curl -H headers become request headers with lower-cased names
  it("writes the header x-trace-id: 42 for curl -H 'X-Trace-Id: 42'", function()
    local lines = paste("curl -H 'X-Trace-Id: 42' https://api.example.com/items")

    assert.is_true(vim.tbl_contains(lines, "x-trace-id: 42"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Curl -d makes the method POST with a form-urlencoded type
  it("writes a POST request with the body name=kulala and a form-urlencoded Content-Type for curl -d", function()
    local lines = paste("curl -d 'name=kulala' https://api.example.com/items")

    assert.is_true(vim.tbl_contains(lines, "POST https://api.example.com/items"))
    assert.is_true(vim.tbl_contains(lines, "name=kulala"))
    assert.is_true(vim.tbl_contains(lines, "content-type: application/x-www-form-urlencoded"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Curl --json sets JSON Content-Type and Accept headers
  it("writes the headers content-type and accept with application/json for curl --json", function()
    local lines = paste([[curl --json '{"a": 1}' https://api.example.com/items]])

    assert.is_true(vim.tbl_contains(lines, "content-type: application/json"))
    assert.is_true(vim.tbl_contains(lines, "accept: application/json"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Curl http version flags set the HTTP version of the request
  it("writes the request line with HTTP/1.1 for curl --http1.1", function()
    local lines = paste("curl --http1.1 https://api.example.com/status")

    assert.is_true(vim.tbl_contains(lines, "GET https://api.example.com/status HTTP/1.1"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Curl http version flags set the HTTP version of the request
  it("writes the request line with HTTP/2 for curl --http2", function()
    local lines = paste("curl --http2 https://api.example.com/status")

    assert.is_true(vim.tbl_contains(lines, "GET https://api.example.com/status HTTP/2"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Curl http version flags set the HTTP version of the request
  it("writes the request line with HTTP/3 for curl --http3", function()
    local lines = paste("curl --http3 https://api.example.com/status")

    assert.is_true(vim.tbl_contains(lines, "GET https://api.example.com/status HTTP/3"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Pasted -b and -A become Cookie and user-agent headers
  it("writes the Cookie header sid=abc and the user-agent header kulala-test/1.0", function()
    local lines = paste("curl -b 'sid=abc' -A 'kulala-test/1.0' https://api.example.com/status")

    assert.is_true(vim.tbl_contains(lines, "Cookie: sid=abc"))
    assert.is_true(vim.tbl_contains(lines, "user-agent: kulala-test/1.0"))
  end)
end)
