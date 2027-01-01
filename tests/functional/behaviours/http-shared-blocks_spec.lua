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

local function has_header(cmd, value)
  return vim.tbl_contains(cmd, value)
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

describe("HTTP shared blocks (integration)", function()
  before_each(setup_each)
  after_each(teardown_each)

  -- @scenario specs/behaviours/http-shared-blocks.feature: Shared variables and metadata apply to the requests that follow
  it("sends a GET to api.example.com/status when the shared block sets base for the request that follows", function()
    open_doc {
      "### Shared",
      "@base = https://api.example.com",
      "",
      "###",
      "GET {{base}}/status",
    }

    run(nil)

    assert.is_same({ "https://api.example.com/status" }, sent_urls())
    assert.is_same("GET", flag_value(sent[1].cmd, "-X"))
  end)

  -- @scenario specs/behaviours/http-shared-blocks.feature: Shared headers apply only when the Shared block uses NOP
  it("carries the X-Shared header on the GET request when the Shared block uses NOP", function()
    open_doc {
      "### Shared",
      "NOP",
      "X-Shared: yes",
      "",
      "###",
      "GET https://api.example.com/status",
    }

    run(nil)

    assert.is_true(has_header(sent[#sent].cmd, "X-Shared:yes"))
  end)

  -- @scenario specs/behaviours/http-shared-blocks.feature: Shared headers apply only when the Shared block uses NOP
  it("does not carry the X-Shared header on the GET request when the Shared block does not use NOP", function()
    open_doc {
      "### Shared",
      "GET https://api.example.com/shared",
      "X-Shared: yes",
      "",
      "###",
      "GET https://api.example.com/status",
    }

    run(nil)

    assert.is_same("https://api.example.com/status", sent_urls()[#sent])
    assert.is_false(has_header(sent[#sent].cmd, "X-Shared:yes"))
  end)

  -- @scenario specs/behaviours/http-shared-blocks.feature: A Shared block with no URL runs its scripts only
  it("sets marker to 1 and sends only the GET request when the Shared block has no URL", function()
    open_doc {
      "### Shared",
      "< {%",
      "-- lua",
      "client.global.marker = 1",
      "%}",
      "",
      "###",
      "GET https://api.example.com/status",
    }

    run(nil)

    assert.is_same({ "https://api.example.com/status" }, sent_urls())
    assert.is_same(1, DB.current_request.environment.marker)
  end)
end)
