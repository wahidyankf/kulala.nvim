-- Unit coverage for lua/kulala/augroups/init.lua: the variable info float. The cursor moves in a scratch buffer, the
-- timer and the float window are doubles, and the test fires the timer by hand, so no real time passes.
local Augroups = require("kulala.augroups")
local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Db = require("kulala.db")
local Float = require("kulala.ui.float")
local Std = require("unit.coverage.stdlib_doubles")

local GROUP = "kulala_show_variable_info_text"

describe("variable info float", function()
  local snapshot, saved_eventignore

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    Config.options.ui.show_variable_info_text = "float"
    saved_eventignore = vim.o.eventignore
    vim.o.eventignore = "FileType"

    local buf = vim.api.nvim_create_buf(false, true)
    D.bufs[#D.bufs + 1] = buf
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "### Get", "@host = api.test", "GET {{host}}/x" })
    vim.api.nvim_set_current_buf(buf)
    Db.set_current_buffer(buf)
    vim.bo.filetype = "http"
  end)

  after_each(function()
    pcall(vim.api.nvim_clear_autocmds, { group = GROUP })
    Std.restore()
    vim.o.eventignore = saved_eventignore
    snapshot:revert()
    D.reset()
  end)

  it("shows the value of the variable under the cursor, and closes the float when the buffer is deleted", function()
    local timer_callback
    Std.replace(
      vim.fn,
      "timer_start",
      spy.new(function(_, callback)
        timer_callback = callback
        return 7
      end)
    )
    local timer_stop = Std.replace(vim.fn, "timer_stop", spy.new(function() end))
    local create = stub(Float, "create", { win = 77 })
    stub(vim.api, "nvim_win_is_valid", true)
    local win_close = stub(vim.api, "nvim_win_close")

    Augroups.setup()
    vim.api.nvim_win_set_cursor(0, { 3, 7 })
    vim.api.nvim_exec_autocmds("CursorMoved", { group = GROUP })
    assert.is_true(
      vim.wait(5000, function()
        return timer_callback ~= nil
      end, 10),
      "the cursor timer was not started"
    )
    timer_callback()

    assert
      .stub(create)
      .was_called_with("host = api.test", { relative = "cursor", border = "rounded", auto_size = true })

    vim.api.nvim_exec_autocmds("BufDelete", { group = GROUP })

    assert.stub(win_close).was_called_with(77, true)
    assert.spy(timer_stop).was_called_with(7)
  end)

  it("does not fail when the buffer is deleted after its float window was closed", function()
    local timer_callback
    Std.replace(
      vim.fn,
      "timer_start",
      spy.new(function(_, callback)
        timer_callback = callback
        return 7
      end)
    )
    Std.replace(vim.fn, "timer_stop", spy.new(function() end))
    local float_buf = vim.api.nvim_create_buf(false, true)
    D.bufs[#D.bufs + 1] = float_buf
    local closed_win =
      vim.api.nvim_open_win(float_buf, false, { relative = "editor", row = 0, col = 0, width = 10, height = 2 })
    vim.api.nvim_win_close(closed_win, true)
    stub(Float, "create", { win = closed_win })

    Augroups.setup()
    vim.api.nvim_win_set_cursor(0, { 3, 7 })
    vim.api.nvim_exec_autocmds("CursorMoved", { group = GROUP })
    assert.is_true(
      vim.wait(5000, function()
        return timer_callback ~= nil
      end, 10),
      "the cursor timer was not started"
    )
    timer_callback()

    local on_buf_delete = assert(vim.api.nvim_get_autocmds({ group = GROUP, event = "BufDelete" })[1].callback)
    assert.is_true(pcall(on_buf_delete))
  end)
end)
