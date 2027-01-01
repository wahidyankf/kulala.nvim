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

local function flag_value(cmd, flag)
  for i, item in ipairs(cmd) do
    if item == flag then return cmd[i + 1] end
  end
end

local function has_header(cmd, value)
  return vim.tbl_contains(cmd, value)
end

local function body_sent(cmd)
  local path = flag_value(cmd, "--data-binary")
  return path and read_file(path:sub(2))
end

local function run(line_nr)
  CMD.run_parser(nil, line_nr, function()
    return true
  end)
  vim.wait(3000, function()
    return CMD.queue.done >= CMD.queue.total
  end)
  vim.wait(50)
end

-- Opens a real buffer named inside the temporary directory, so relative import and run paths resolve on disk.
local function open_doc(lines, name)
  return h.create_buf(lines, dir .. "/" .. (name or "main") .. ".http")
end

local function setup_each()
  dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  sent = {}
  stub_curl()
  CONFIG.set { debug = 3 }
end

local function teardown_each()
  h.delete_all_bufs()
  vim.system = real_system
  vim.print = real_print
  vim.fn.confirm = real_confirm
  CONFIG.set { debug = 3 }
  DB.global_data.replay = nil
  require("kulala.utils.fs").delete_file(require("kulala.utils.fs").get_global_scripts_variables_file_path())
  vim.fn.delete(dir, "rf")
end

describe("HTTP scripts and request flow (integration)", function()
  before_each(setup_each)
  after_each(teardown_each)

  -- @scenario specs/behaviours/http-scripts-and-flow.feature: A delay tag waits before the request is sent
  it("sends the request at least 500 milliseconds after the send starts when it has a delay tag", function()
    open_doc {
      "# @delay 500",
      "GET https://api.example.com/status",
    }

    local started = vim.uv.hrtime()
    run(nil)

    assert.is_same(1, #sent)
    assert.is_true((sent[1].at - started) / 1e6 >= 500)
  end)

  -- @scenario specs/behaviours/http-scripts-and-flow.feature: A pre-request script runs before the request is sent
  it("sends the X-Stage header set by an inline pre-request script", function()
    open_doc {
      "< {%",
      "-- lua",
      "request.headers['X-Stage'] = 'pre'",
      "%}",
      "",
      "GET https://api.example.com/status",
    }

    run(nil)

    assert.is_true(has_header(sent[1].cmd, "X-Stage:pre"))
  end)

  -- @scenario specs/behaviours/http-scripts-and-flow.feature: A pre-request script runs before the request is sent
  it("sends the X-Stage header set by a pre-request script file", function()
    local script = dir .. "/pre.lua"
    write_file(script, "request.headers['X-Stage'] = 'pre'\n")
    open_doc {
      "< " .. script,
      "",
      "GET https://api.example.com/status",
    }

    run(nil)

    assert.is_true(has_header(sent[1].cmd, "X-Stage:pre"))
  end)

  -- @scenario specs/behaviours/http-scripts-and-flow.feature: A post-request script runs after the response arrives
  it("sends the body 200 in the later request when the post-request script stores the status", function()
    open_doc {
      "GET https://api.example.com/status",
      "",
      "> {%",
      "-- lua",
      "client.global.lastStatus = response.response_code",
      "%}",
      "",
      "###",
      "POST https://api.example.com/report",
      "Content-Type: text/plain",
      "",
      "{{lastStatus}}",
    }

    run(0)

    assert.is_same(2, #sent)
    assert.is_same("200", body_sent(sent[2].cmd))
  end)
end)
