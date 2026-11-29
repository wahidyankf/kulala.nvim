-- Unit coverage of kulala.inlay: the line lookup, the sign and extmark clearing, and the signcolumn display.
-- The buffers and windows are the editor's own in-memory state; no file or process is touched.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local INLAY = require("kulala.inlay")

describe("kulala.inlay", function()
  local snapshot, saved_options, saved_buffer
  local NS = vim.api.nvim_create_namespace("kulala_inlay_hints")
  local buffers = {}

  before_each(function()
    snapshot = assert:snapshot()
    saved_options, saved_buffer = CONFIG.options, DB.current_buffer
    CONFIG.options = vim.tbl_deep_extend("keep", vim.deepcopy(CONFIG.defaults), vim.deepcopy(CONFIG.defaults.ui))
  end)

  after_each(function()
    snapshot:revert()
    CONFIG.options, DB.current_buffer = saved_options, saved_buffer
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    buffers = {}
  end)

  -- A scratch buffer with the given lines, shown in the current window and set as the request buffer.
  local function document(lines)
    local buf = vim.api.nvim_create_buf(false, true)
    table.insert(buffers, buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_set_current_buf(buf)
    DB.set_current_buffer(buf)
    return buf
  end

  -- An in-memory store of the kulala signs: vim.fn.sign_place, sign_unplace and sign_getplaced answer from it.
  local function sign_store()
    local placed = {}
    stub(vim.fn, "sign_place", function(id, group, name, buf, opts)
      table.insert(placed, { id = id, group = group, name = name, buf = buf, lnum = opts.lnum })
      return id
    end)
    stub(vim.fn, "sign_unplace", function(group, opts)
      for i = #placed, 1, -1 do
        local s = placed[i]
        local same = s.group == group
          and (opts.buffer == nil or s.buf == opts.buffer)
          and (opts.id == nil or s.id == opts.id)
          and (opts.name == nil or s.name == opts.name)
        if same then table.remove(placed, i) end
      end
      return 0
    end)
    stub(vim.fn, "sign_getplaced", function(buf, opts)
      local signs = {}
      for _, s in ipairs(placed) do
        if s.buf == buf and s.group == opts.group then
          table.insert(signs, { id = s.id, name = s.name, lnum = s.lnum })
        end
      end
      return { { bufnr = buf, signs = signs } }
    end)
    return placed
  end

  describe("get_current_line_number", function()
    it("answers the cursor line of the window that shows the request buffer", function()
      local buf = document { "one", "two", "three", "four" }
      vim.api.nvim_win_set_cursor(0, { 3, 0 })

      assert.are.equal(3, INLAY.get_current_line_number())
      assert.are.equal(buf, DB.get_current_buffer())
    end)
  end)

  describe("clear", function()
    it("removes every kulala sign and the inlay text when no name is given", function()
      local buf = document { "one", "two", "three" }
      local placed = sign_store()
      vim.fn.sign_place(2, "kulala", "kulala.done", buf, { lnum = 2 })
      vim.fn.sign_place(3, "kulala", "kulala.error", buf, { lnum = 3 })
      INLAY.show(buf, "done", 1, "text")

      INLAY.clear()
      assert.are.same({}, placed)
      assert.are.same({}, vim.api.nvim_buf_get_extmarks(buf, NS, 0, -1, {}))
    end)

    it("removes only the signs with the given name", function()
      local buf = document { "one", "two", "three" }
      local placed = sign_store()
      vim.fn.sign_place(2, "kulala", "kulala.done", buf, { lnum = 2 })
      vim.fn.sign_place(3, "kulala", "kulala.error", buf, { lnum = 3 })

      INLAY.clear("kulala.done")
      local left = vim.tbl_map(function(s)
        return s.name
      end, placed)
      assert.are.same({ "kulala.error" }, left)
    end)
  end)

  describe("show with the signcolumn", function()
    it("places the sign on the line above the request and keeps the elapsed text", function()
      local buf = document { "GET https://example.com", "", "" }
      local placed = sign_store()
      CONFIG.options.show_icons = "signcolumn"

      INLAY.show(buf, "done", 2, "1.2s")

      assert.are.equal(1, #placed)
      assert.are.equal("kulala.done", placed[1].name)
      assert.are.equal(1, placed[1].lnum)

      local marks = vim.api.nvim_buf_get_extmarks(buf, NS, 0, -1, { details = true })
      assert.are.equal("1.2s", marks[1][4].virt_text[1][1])
    end)
  end)

  describe("show from a scheduled callback", function()
    it("does nothing when the buffer was deleted before the callback runs", function()
      local buf = document { "GET https://example.com", "", "" }
      CONFIG.options.show_icons = "on_request"
      local callbacks = {}
      stub(vim, "schedule", function(callback)
        table.insert(callbacks, callback)
      end)

      vim.schedule(function()
        INLAY.show(buf, "done", 2, "1.2s")
      end)
      vim.api.nvim_buf_delete(buf, { force = true })

      assert.has_no.errors(function()
        for _, callback in ipairs(callbacks) do
          callback()
        end
      end)
    end)
  end)
end)
