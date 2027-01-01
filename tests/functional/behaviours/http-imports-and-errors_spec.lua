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

local function write_file(path, content)
  local f = assert(io.open(path, "w"))
  f:write(content)
  f:close()
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local content = f:read("*a")
  f:close()
  return content
end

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

local function sent_urls()
  return vim.tbl_map(function(s)
    return s.cmd[#s.cmd]
  end, sent)
end

local function flag_value(cmd, flag)
  for i, item in ipairs(cmd) do
    if item == flag then return cmd[i + 1] end
  end
end

local function body_sent(cmd)
  local path = flag_value(cmd, "--data-binary")
  return path and read_file(path:sub(2))
end

local function run(line_nr)
  -- The document is the buffer the test just opened: the request source is the kulala current buffer, not the window's.
  DB.set_current_buffer()
  CMD.run_parser(nil, line_nr, function()
    return true
  end)
  -- The run has ended once the queue is idle: every request is sent and its response is handled. The wait returns as
  -- soon as that holds; the timeout only bounds a run that never ends, on a machine that may be busy.
  vim.wait(10000, function()
    return CMD.queue.status ~= "running"
  end)
end

-- Opens a real buffer named inside the temporary directory, so relative import and run paths resolve on disk.
local function open_doc(lines, name)
  return h.create_buf(lines, dir .. "/" .. (name or "main") .. ".http")
end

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

describe("HTTP imports, runs and document errors (integration)", function()
  before_each(setup_each)
  after_each(teardown_each)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: Import and run lines bring in another file
  it("sends the body eu when an import line brings in a file that sets region to eu", function()
    write_file(dir .. "/vars.http", "@region = eu\n")
    open_doc {
      "import ./vars.http",
      "POST https://api.example.com/upload",
      "Content-Type: text/plain",
      "",
      "{{region}}",
    }

    run(nil)

    assert.is_same(1, #sent)
    assert.is_same("eu", body_sent(sent[1].cmd))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: Import and run lines bring in another file
  it("sends the GET request in other.http to api.example.com when a run line names the file", function()
    write_file(dir .. "/other.http", "GET https://api.example.com/status\n")
    open_doc {
      "run ./other.http",
      "",
      "###",
      "POST https://api.example.com/upload",
      "Content-Type: text/plain",
      "",
      "{{region}}",
    }

    run(0)

    assert.is_true(vim.tbl_contains(sent_urls(), "https://api.example.com/status"))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A run line with a hash name runs that named request
  it("sends the login request once when a run line names it with a hash", function()
    open_doc {
      "# @name login",
      "GET https://api.example.com/login",
      "",
      "###",
      "run #login",
    }

    run(5)

    assert.is_same({ "https://api.example.com/login" }, sent_urls())
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A run line with variables overrides them for that run
  it("sends the run request to /users/grace when the run line sets user to grace", function()
    open_doc {
      "@user = ada",
      "",
      "# @name getUser",
      "GET https://api.example.com/users/{{user}}",
      "",
      "###",
      "run #getUser (@user=grace)",
    }

    run(7)

    assert.is_same({ "https://api.example.com/users/grace" }, sent_urls())
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: Nested import and run chains are followed
  it("sends the body abc that a nested import chain sets as token", function()
    write_file(dir .. "/b.http", "import ./c.http\n")
    write_file(dir .. "/c.http", "@token = abc\n")
    open_doc {
      "run ./b.http",
      "",
      "###",
      "POST https://api.example.com/submit",
      "Content-Type: text/plain",
      "",
      "{{token}}",
    }

    run(0)

    assert.is_same(1, #sent)
    assert.is_same("abc", body_sent(sent[1].cmd))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A missing import or run file or deep nesting logs a warning
  it("logs a warning that names absent.http when the import file is missing", function()
    capture_logs()
    open_doc {
      "import ./absent.http",
      "GET https://api.example.com/status",
    }

    run(0)

    assert.is_true(logged("absent.http' was not found."))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A missing import or run file or deep nesting logs a warning
  it("logs the nesting depth limit warning when the run chain is nested more than ten levels deep", function()
    capture_logs()
    for i = 1, 11 do
      write_file(dir .. "/n" .. i .. ".http", "run ./n" .. (i + 1) .. ".http\n")
    end
    write_file(dir .. "/n12.http", "GET https://api.example.com/deep\n")
    open_doc { "run ./n1.http" }

    run(0)

    assert.is_true(logged("More than 10 nested run/imports detected"))
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A document that cannot be parsed logs a parse error with a traceback
  it("logs an Errors parsing the document error with a traceback", function()
    capture_logs()
    CONFIG.set { debug = true }
    replace(vim.fn, "confirm", function()
      return 2
    end)
    open_doc {
      "GET https://api.example.com/status",
      "",
      "###",
      "run #login (@token=[abc)",
    }

    run(0)

    assert.is_true(logged("Errors parsing the document"))
    assert.is_true(logged("stack traceback:"))
  end)
end)
