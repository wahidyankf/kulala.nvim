-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
-- Unit binding for http-inspect-and-replay.feature.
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

describe("HTTP inspect and replay", function()
  local UI = require("kulala.ui")
  local Inspect = require("kulala.parser.inspect")

  before_each(setup_each)
  after_each(teardown_each)

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Inspect shows the method, URL, headers and body of a request
  it('shows POST, the URL, the Content-Type header and the body {"a": 1} of the request', function()
    open_document {
      "POST https://api.example.com/items",
      "Content-Type: application/json",
      "",
      '{"a": 1}',
    }

    local contents = Inspect.get_contents()

    local text = table.concat(contents, "\n")
    assert.is_true(text:find("POST https://api.example.com/items", 1, true) ~= nil)
    assert.is_true(vim.tbl_contains(contents, "Content-Type: application/json"))
    assert.is_true(vim.tbl_contains(contents, '{"a": 1}'))
  end)

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Replay sends the last request again from any buffer
  it("sends the GET request for /status a second time when replay runs from another buffer", function()
    CONFIG.set { default_view = "body", display_mode = "split" }
    open_document { "GET https://api.example.com/status" }
    run_document(nil)
    assert.is_same(1, #D.sent)

    open_document { "some other buffer" }
    UI.replay()
    pump(2000, function()
      return #D.sent == 2
    end)

    assert.is_same({ "https://api.example.com/status", "https://api.example.com/status" }, sent_urls())
    assert.is_same("GET", flag_value(D.sent[2], "-X"))
  end)

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Inspect in a buffer with no request logs that none were found
  it("logs that no request was found for a buffer that holds only a comment", function()
    open_document { "# no requests here" }

    local contents = Inspect.get_contents()

    assert.are.same({}, contents)
    ---@param message string
    assert.is_true(vim.iter(D.logs):any(function(message)
      return message:find("No requests found in the document", 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Parsing a .http file with two requests saves one request.json file in the cache folder
  it("saves one request.json that describes the request that was parsed", function()
    open_document { "GET https://api.example.com/one", "", "###", "GET https://api.example.com/two" }

    require("kulala.parser.request").parse()

    local json_files = vim
      .iter(vim.tbl_keys(D.files))
      ---@param path string
      :filter(function(path)
        return path:match("%.json$") ~= nil
      end)
      :totable()
    assert.are.same({ require("kulala.globals").REQUEST_FILE }, json_files)
    assert.is_same("https://api.example.com/one", vim.json.decode(D.files[json_files[1]]).url)
  end)
end)
