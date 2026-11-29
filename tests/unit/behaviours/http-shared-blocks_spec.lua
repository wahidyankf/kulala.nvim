-- Unit binding for http-shared-blocks.feature.
-- Behaviour unit specs. Hermetic: every boundary is a double for one test (see tests/unit/README.md).
local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local Waits = require("unit.waits")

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
local function run_document(line_nr)
  CMD.run_parser(nil, line_nr, function()
    return true
  end)
  pump(3000, function()
    return CMD.queue.done >= CMD.queue.total
  end)
  Waits.drain()
  return D.sent
end

local function sent_urls()
  return vim.tbl_map(function(cmd)
    return cmd[#cmd]
  end, D.sent)
end

local function setup_each()
  install_doubles()
  CONFIG.set { debug = 3 }
  DB.global_data.responses = {}
  DB.global_data.replay = nil
end

local function teardown_each()
  CMD.queue:reset()
  Waits.drain()
  for _, buf in ipairs(bufs) do
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
  end
  bufs = {}
  restore_doubles()
  CONFIG.set { debug = 3 }
end

local function index_of(list, value)
  for i, item in ipairs(list) do
    if item == value then return i end
  end
end

local function flag_value(cmd, flag)
  local i = index_of(cmd, flag)
  return i and cmd[i + 1]
end

local function has_flag(cmd, value)
  return vim.tbl_contains(cmd, value)
end

describe("HTTP shared blocks", function()
  before_each(setup_each)
  after_each(teardown_each)

  -- @scenario specs/behaviours/http-shared-blocks.feature: Shared variables and metadata apply to the requests that follow
  it("sends a GET to api.example.com/status when the shared block sets base and the request uses it", function()
    open_document {
      "### Shared",
      "@base = https://api.example.com",
      "",
      "###",
      "GET {{base}}/status",
    }

    run_document(nil)

    assert.is_same({ "https://api.example.com/status" }, sent_urls())
    assert.is_same("GET", flag_value(D.sent[1], "-X"))
  end)

  -- @scenario specs/behaviours/http-shared-blocks.feature: A Shared each block runs its shared requests before each request
  it("sends a login request before each status request when the Shared each block holds the login", function()
    open_document {
      "### Shared each",
      "POST https://api.example.com/login",
      "",
      "###",
      "GET https://api.example.com/status",
      "",
      "###",
      "GET https://api.example.com/status",
    }

    run_document(0)

    assert.is_same({
      "https://api.example.com/login",
      "https://api.example.com/status",
      "https://api.example.com/login",
      "https://api.example.com/status",
    }, sent_urls())
  end)

  -- @scenario specs/behaviours/http-shared-blocks.feature: Shared headers apply only when the Shared block uses NOP
  it("carries the X-Shared header on the GET request when the Shared block uses NOP", function()
    open_document {
      "### Shared",
      "NOP",
      "X-Shared: yes",
      "",
      "###",
      "GET https://api.example.com/status",
    }

    run_document(nil)

    assert.is_true(has_flag(D.sent[#D.sent], "X-Shared:yes"))
  end)

  -- @scenario specs/behaviours/http-shared-blocks.feature: Shared headers apply only when the Shared block uses NOP
  it("does not carry the X-Shared header on the GET request when the Shared block does not use NOP", function()
    open_document {
      "### Shared",
      "GET https://api.example.com/shared",
      "X-Shared: yes",
      "",
      "###",
      "GET https://api.example.com/status",
    }

    run_document(nil)

    assert.is_false(has_flag(D.sent[#D.sent], "X-Shared:yes"))
    assert.is_same("https://api.example.com/status", D.sent[#D.sent][#D.sent[#D.sent]])
  end)

  -- @scenario specs/behaviours/http-shared-blocks.feature: A Shared block with no URL runs its scripts only
  it("sets marker to 1 and sends only the GET request when the Shared block has no URL", function()
    open_document {
      "### Shared",
      "< {%",
      "-- lua",
      "client.global.marker = 1",
      "%}",
      "",
      "###",
      "GET https://api.example.com/status",
    }

    run_document(nil)

    assert.is_same({ "https://api.example.com/status" }, sent_urls())
    assert.is_same(1, DB.current_request.environment.marker)
  end)
end)
