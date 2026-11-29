-- Unit binding for http-curl-import.feature.
-- Behaviour unit specs. Hermetic: every boundary is a double for one test (see tests/unit/README.md).
local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")

-- Captured before any test runs, so the pump can drain the loop while vim.wait is replaced.
local REAL_WAIT = vim.wait

-- The doubles of the current test: an in-memory file store, the commands handed to vim.system, the logged
-- messages and the ordered events. Each replaced function is put back by teardown, in reverse order.
local D = {}
local reverts = {}

local function swap(owner, key, replacement)
  reverts[#reverts + 1] = stub(owner, key, replacement)
end

local function pump(timeout, predicate)
  REAL_WAIT(timeout or 2000, predicate or function()
    return false
  end, 5)
end

local function install_doubles()
  D.files, D.sent, D.logs, D.events, D.temp_n, D.stats = {}, {}, {}, {}, 0, nil

  swap(FS, "read_file", function(path)
    if path then return D.files[path] end
  end)
  swap(FS, "write_file", function(path, content)
    D.files[path] = content
    return true
  end)
  swap(FS, "file_exists", function(path)
    return D.files[path] ~= nil
  end)
  swap(FS, "get_current_buffer_dir", function()
    return "/unit"
  end)
  swap(FS, "get_plugin_tmp_dir", function()
    return "/unit/cache/kulala"
  end)
  swap(FS, "ensure_dir_exists", function() end)
  swap(FS, "delete_cached_files", function() end)
  -- The real call empties the request-scoped script variables before each queued request; the global ones stay.
  swap(FS, "delete_request_scripts_files", function()
    for path in pairs(D.files) do
      if path:find("/scripts/requests/", 1, true) then D.files[path] = nil end
    end
  end)
  swap(FS, "get_uuid", function()
    return "uuid"
  end)
  local function temp()
    D.temp_n = D.temp_n + 1
    local path = "/unit/tmp/" .. D.temp_n
    D.files[path] = ""
    return path
  end
  swap(FS, "get_temp_file", temp)
  swap(FS, "get_binary_temp_file", temp)
  -- The body writer opens its temp file through this seam; the handle appends into the in-memory store.
  swap(FS, "open_handle", function(path)
    local handle = {}
    function handle.write(self, text)
      D.files[path] = (D.files[path] or "") .. text
      return self
    end
    function handle.close()
      return true
    end
    return handle
  end)

  -- vim.fs walks the disk through vim.uv; no project file is looked up in a unit test.
  swap(vim.fs, "find", function()
    return {}
  end)
  swap(vim.fs, "root", function()
    return nil
  end)

  swap(vim.fn, "confirm", function()
    return 2
  end)
  swap(vim.fn, "executable", function()
    return 1
  end)
  swap(vim.fn, "localtime", function()
    return 0
  end)
  swap(vim.fn, "getfsize", function()
    return 0
  end)
  swap(vim.uv, "hrtime", function()
    return 0
  end)

  swap(vim, "print", function(...)
    D.logs[#D.logs + 1] = table.concat(vim.tbl_map(tostring, { ... }), " ")
  end)

  -- A delay is a wait without a condition: it is recorded and returns at once, so no clock is read.
  swap(vim, "wait", function(timeout, cond, interval, fast)
    if cond == nil then
      D.events[#D.events + 1] = "wait " .. tostring(timeout)
      return true
    end
    return REAL_WAIT(timeout, cond, interval, fast)
  end)

  -- The send: the argv is recorded, and the exit callback runs at once with a successful exit.
  swap(vim, "system", function(cmd, _, on_exit)
    D.sent[#D.sent + 1] = cmd
    D.events[#D.events + 1] = "send " .. cmd[#cmd]
    -- The stats the curl format writes: the status the server answered with.
    local result = { code = 0, signal = 0, stdout = D.stats or '{"response_code": 200}', stderr = "" }
    if on_exit then on_exit(result) end
    return {
      wait = function()
        return result
      end,
      kill = function() end,
    }
  end)
end

local function restore_doubles()
  for i = #reverts, 1, -1 do
    reverts[i]:revert()
  end
  reverts = {}
end

local bufs = {}

-- Opens a scratch buffer that holds the document. The name is absolute and ends in .http, so no file is read.
local function open_document(lines)
  local buf = vim.api.nvim_create_buf(true, true)
  bufs[#bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. ".http")
  DB.set_current_buffer(buf)
  return buf
end

-- Runs the document the way the run command does, and returns once the queue has drained.

local function logged(text)
  return vim.iter(D.logs):any(function(line)
    return line:find(text, 1, true) ~= nil
  end)
end

local function setup_each()
  install_doubles()
  CONFIG.set { debug = 3 }
  DB.global_data.responses = {}
  DB.global_data.previous_response_pos = 0
  DB.global_data.replay = nil
end

local function teardown_each()
  CMD.queue:reset()
  pump(50)
  for _, buf in ipairs(bufs) do
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
  end
  bufs = {}
  restore_doubles()
  CONFIG.set { debug = 3 }
end

-- In-memory clipboard provider, as tests/test_helper does, so the + register needs no display or xclip.
local clipboard = { ["+"] = { "" }, ["*"] = { "" } }
local saved_clipboard
local function use_memory_clipboard()
  saved_clipboard = vim.g.clipboard
  vim.g.clipboard = {
    name = "in-memory (unit)",
    copy = {
      ["+"] = function(lines)
        clipboard["+"] = lines
      end,
      ["*"] = function(lines)
        clipboard["*"] = lines
      end,
    },
    paste = {
      ["+"] = function()
        return { clipboard["+"], "v" }
      end,
      ["*"] = function()
        return { clipboard["*"], "v" }
      end,
    },
    cache_enabled = 0,
  }
end

describe("HTTP curl import", function()
  local UI = require("kulala.ui")

  before_each(function()
    setup_each()
    use_memory_clipboard()
  end)
  after_each(function()
    teardown_each()
    vim.g.clipboard = saved_clipboard
  end)

  -- Puts the text in the + register, runs Paste from curl in an empty buffer, and returns the buffer lines.
  local function paste(text)
    vim.fn.setreg("+", text)
    open_document {}
    UI.from_curl()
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
