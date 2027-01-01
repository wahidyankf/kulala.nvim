-- Unit binding for http-imports-and-errors.feature.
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

local function logged(text)
  ---@param line string
  return vim.iter(D.logs):any(function(line)
    return line:find(text, 1, true) ~= nil
  end)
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

local function body_sent(cmd)
  local i = index_of(cmd, "--data-binary")
  return i and D.files[cmd[i + 1]:sub(2)]
end

describe("HTTP imports, runs and document errors", function()
  before_each(setup_each)
  after_each(teardown_each)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: Import and run lines bring in another file
  it("sends the body eu when an import line brings in the variable region", function()
    D.files["/unit/vars.http"] = "@region = eu\n"
    open_document {
      "import ./vars.http",
      "POST https://api.example.com/upload",
      "Content-Type: text/plain",
      "",
      "{{region}}",
    }

    run_document(0)

    assert.is_same(1, #D.sent)
    assert.is_same("https://api.example.com/upload", D.sent[1][#D.sent[1]])
    assert.is_same("eu", body_sent(D.sent[1]))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: Import and run lines bring in another file
  it("sends the GET request from other.http to api.example.com when a run line names it", function()
    D.files["/unit/other.http"] = "GET https://api.example.com/status\n"
    open_document {
      "run ./other.http",
      "",
      "###",
      "POST https://api.example.com/upload",
      "Content-Type: text/plain",
      "",
      "{{region}}",
    }

    run_document(0)

    assert.is_true(vim.tbl_contains(sent_urls(), "https://api.example.com/status"))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A run line with a hash name runs that named request
  it("sends the login request once when a run line names it with a hash", function()
    open_document {
      "# @name login",
      "GET https://api.example.com/login",
      "",
      "###",
      "run #login",
    }

    run_document(5)

    assert.is_same({ "https://api.example.com/login" }, sent_urls())
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A run line with variables overrides them for that run
  it("sends the run request to /users/grace when the run line sets user to grace", function()
    open_document {
      "@user = ada",
      "",
      "# @name getUser",
      "GET https://api.example.com/users/{{user}}",
      "",
      "###",
      "run #getUser (@user=grace)",
    }

    run_document(7)

    assert.is_same({ "https://api.example.com/users/grace" }, sent_urls())
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: Nested import and run chains are followed
  it("sends the body abc that a nested import chain sets as token", function()
    D.files["/unit/b.http"] = "import ./c.http\n"
    D.files["/unit/c.http"] = "@token = abc\n"
    open_document {
      "run ./b.http",
      "",
      "###",
      "POST https://api.example.com/submit",
      "Content-Type: text/plain",
      "",
      "{{token}}",
    }

    run_document(0)

    assert.is_same(1, #D.sent)
    assert.is_same("abc", body_sent(D.sent[1]))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A missing import or run file or deep nesting logs a warning
  it("logs a warning that names absent.http when the import file is missing", function()
    open_document {
      "import ./absent.http",
      "GET https://api.example.com/status",
    }

    run_document(0)

    assert.is_true(logged("The file '/unit/absent.http' was not found."))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A missing import or run file or deep nesting logs a warning
  it("logs the nesting depth limit warning when the run chain is nested more than ten levels deep", function()
    for i = 1, 11 do
      D.files["/unit/n" .. i .. ".http"] = "run ./n" .. (i + 1) .. ".http\n"
    end
    D.files["/unit/n12.http"] = "GET https://api.example.com/deep\n"
    open_document { "run ./n1.http" }

    run_document(0)

    assert.is_true(logged("More than 10 nested run/imports detected"))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A document that cannot be parsed logs a parse error with a traceback
  it("logs an Errors parsing the document error with a traceback", function()
    CONFIG.set { debug = true }
    open_document {
      "GET https://api.example.com/status",
      "",
      "###",
      "run #login (@token=[abc)",
    }

    run_document(0)

    assert.is_true(logged("Errors parsing the document"))
    assert.is_true(logged("stack traceback:"))
  end)
end)
