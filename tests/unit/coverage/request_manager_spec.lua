-- Unit coverage of kulala.ui.request_manager: the request picker (snacks, telescope or the selector) and the jump to a
-- request. The document is a scratch buffer; the picker plugins are doubles (tests/unit/coverage/pickers.lua).
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Logger = require("kulala.logger")
local Pickers = require("unit.coverage.pickers")
local Ui = require("kulala.ui")

describe("kulala.ui.request_manager", function()
  local snapshot, saved_options, saved_buffer
  local restore_pickers, manager
  local buffers = {}

  local DOCUMENT = {
    "### first",
    "GET https://example.com/a",
    "",
    "### second",
    "GET https://example.com/b",
  }

  local function document(lines)
    local buf = vim.api.nvim_create_buf(false, true)
    table.insert(buffers, buf)
    vim.bo[buf].filetype = "http"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_set_current_buf(buf)
    DB.set_current_buffer(buf)
    return buf
  end

  local function scratch()
    local buf = vim.api.nvim_create_buf(false, true)
    table.insert(buffers, buf)
    return buf
  end

  -- Captures what the logger reports (info, warn and error) during the test, in order.
  local function printed()
    local messages = {}
    for _, level in ipairs { "info", "warn", "error" } do
      stub(Logger, level, function(message)
        table.insert(messages, message)
      end)
    end
    return messages
  end

  local function cursor_line()
    return vim.api.nvim_win_get_cursor(0)[1]
  end

  before_each(function()
    snapshot = assert:snapshot()
    saved_options = CONFIG.options
    CONFIG.options = vim.tbl_deep_extend("keep", vim.deepcopy(CONFIG.defaults), vim.deepcopy(CONFIG.defaults.ui))
    saved_buffer = DB.current_buffer
    stub(Ui, "open", function() end)
    stub(Ui, "open_all", function() end)
  end)

  after_each(function()
    if restore_pickers then restore_pickers() end
    restore_pickers = nil
    snapshot:revert()
    CONFIG.options = saved_options
    DB.current_buffer = saved_buffer
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    buffers = {}
  end)

  describe("with snacks.picker", function()
    local snacks

    before_each(function()
      document(DOCUMENT)
      snacks = Pickers.snacks(true)
      manager, restore_pickers = Pickers.load("kulala.ui.request_manager", { ["snacks.picker"] = snacks.module })
    end)

    it("lists the document requests in order and moves the cursor to the one chosen", function()
      manager.open()
      local spec = snacks.specs[1]
      assert.are.equal("Document Requests", spec.title)
      local labels = vim.tbl_map(function(item)
        return item.label
      end, spec.items)
      assert.are.same({ "first", "second" }, labels)

      local closed = false
      spec.confirm({
        close = function()
          closed = true
        end,
      }, { label = "first" })
      assert.is_true(closed)
      assert.are.equal(2, cursor_line())
    end)

    it("previews a request in an http buffer", function()
      manager.open()
      local spec = snacks.specs[1]
      local preview_buf = scratch()

      spec.preview { picker = { layout = { wins = { preview = { buf = preview_buf } } } }, item = { label = "second" } }
      assert.are.equal("http", vim.bo[preview_buf].filetype)
      assert.is_truthy(
        table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n"):find("example.com/b", 1, true)
      )
    end)

    it("shows nothing in the preview for a label with no request", function()
      manager.open()
      local spec = snacks.specs[1]
      local preview_buf = scratch()

      spec.preview {
        picker = { layout = { wins = { preview = { buf = preview_buf } } } },
        item = { label = "missing" },
      }
      assert.are.same({ "" }, vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false))
    end)

    it("runs the request chosen with r, moves to it and opens the response", function()
      manager.open()
      local spec = snacks.specs[1]
      local closed = false
      spec.actions.r({
        close = function()
          closed = true
        end,
      }, { label = "second" })

      assert.is_true(closed)
      assert.are.equal(5, cursor_line())
      assert.stub(Ui.open).was.called(1)
    end)

    it("runs every request with a and opens the responses", function()
      manager.open()
      local spec = snacks.specs[1]
      local closed = false
      spec.actions.a {
        close = function()
          closed = true
        end,
      }

      assert.is_true(closed)
      assert.stub(Ui.open_all).was.called(1)
    end)

    it("shows the run keys in the winbar of the preview", function()
      manager.open()
      local winbar = snacks.specs[1].win.preview.wo.winbar
      assert.is_truthy(winbar:find("r: Run", 1, true))
      assert.is_truthy(winbar:find("a: Run all", 1, true))
    end)

    it("logs a warning and opens nothing when the document has no requests", function()
      document { "" }
      local messages = printed()

      manager.open()
      assert.are.same({}, snacks.specs)
      assert.are.same({ "No requests found in the document" }, messages)
    end)
  end)

  describe("with telescope", function()
    local telescope

    before_each(function()
      document(DOCUMENT)
      telescope = Pickers.telescope()
      manager, restore_pickers = Pickers.load("kulala.ui.request_manager", telescope.modules)
    end)

    it("opens a finder of the request names that moves to the one selected", function()
      manager.open()
      assert.is_true(telescope.found)
      assert.are.equal("Search document requests", telescope.spec.prompt_title)
      assert.are.same({ "first", "second" }, telescope.spec.finder.results)

      telescope.selection = { value = "second" }
      telescope.select_default()
      assert.are.equal(5, cursor_line())
      assert.are.equal(1, #telescope.closed)
    end)

    it("logs a warning and opens no finder when the document has no requests", function()
      document { "" }
      local messages = printed()

      manager.open()

      assert.is_falsy(telescope.found)
      assert.are.same({ "No requests found in the document" }, messages)
    end)

    it("previews the highlighted request", function()
      manager.open()
      local buf = scratch()
      telescope.spec.previewer.define_preview({ state = { bufnr = buf } }, { value = "first" })
      assert.is_truthy(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("example.com/a", 1, true))
    end)
  end)

  describe("with the selector", function()
    before_each(function()
      document(DOCUMENT)
      manager, restore_pickers = Pickers.load("kulala.ui.request_manager", {})
    end)

    it("offers the request names and moves to the one chosen", function()
      local offered, prompt
      stub(vim.ui, "select", function(items, opts, on_choice)
        offered, prompt = items, opts.prompt
        on_choice("second")
      end)

      manager.open()
      assert.are.same({ "first", "second" }, offered)
      assert.are.equal("Search requests", prompt)
      assert.are.equal(5, cursor_line())
    end)

    it("logs a warning and offers no names when the document has no requests", function()
      document { "" }
      local messages = printed()
      local select = stub(vim.ui, "select")

      manager.open()

      assert.stub(select).was_not_called()
      assert.are.same({ "No requests found in the document" }, messages)
    end)

    it("keeps the cursor where it is when no request is chosen", function()
      stub(vim.ui, "select", function(_, _, on_choice)
        on_choice(nil)
      end)
      vim.api.nvim_win_set_cursor(0, { 2, 0 })

      manager.open()
      assert.are.equal(2, cursor_line())
    end)
  end)
end)
