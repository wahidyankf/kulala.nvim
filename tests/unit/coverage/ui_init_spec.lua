-- Unit coverage of kulala.ui: the filter, the jump to a response, the view and display toggles, and the help float.
-- The kulala buffer and its window are the editor's own in-memory state; each test closes what it opened.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Float = require("kulala.ui.float")
local GLOBALS = require("kulala.globals")
local Ui = require("kulala.ui")
local stored_response = require("test_helper.fixtures").stored_response

describe("kulala.ui", function()
  local snapshot, saved_options, saved_global, saved_buffer
  local buffers, windows = {}, {}

  before_each(function()
    snapshot = assert:snapshot()
    saved_options = CONFIG.options
    CONFIG.options = vim.tbl_deep_extend("keep", vim.deepcopy(CONFIG.defaults), vim.deepcopy(CONFIG.defaults.ui))
    saved_global = vim.deepcopy(DB.global_data)
    saved_buffer = DB.current_buffer
    DB.global_data.responses = {}
    DB.global_data.current_response_pos = 0
  end)

  after_each(function()
    snapshot:revert()
    for _, win in ipairs(windows) do
      if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
    end
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    buffers, windows = {}, {}
    CONFIG.options = saved_options
    DB.global_data = saved_global
    DB.current_buffer = saved_buffer
  end)

  local function scratch(lines, name)
    local old = vim.fn.bufnr(name or "")
    if name and old > 0 then vim.api.nvim_buf_delete(old, { force = true }) end
    local buf = vim.api.nvim_create_buf(false, true)
    table.insert(buffers, buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    if name then vim.api.nvim_buf_set_name(buf, name) end
    return buf
  end

  local function lines_of(buf)
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end

  describe("toggle_filter", function()
    it("adds the JQ filter line above the body and takes it out again", function()
      local summary_and_body = { "Request: 1/1", "URL: GET https://a", "Buffer: x::1", "", "body one", "body two" }
      local kulala = scratch(summary_and_body, GLOBALS.UI_ID)

      Ui.toggle_filter()
      assert.are.equal("JQ Filter: ", lines_of(kulala)[5])

      Ui.toggle_filter()
      assert.are.same(summary_and_body, lines_of(kulala))
    end)
  end)

  describe("keymap_enter", function()
    it(
      "moves the cursor of the request window to the line of the response and closes a floating kulala window",
      function()
        local request = scratch { "GET https://a", "", "GET https://b" }
        vim.api.nvim_set_current_buf(request)
        DB.set_current_buffer(request)
        DB.global_data.responses = { stored_response { buf = request, line = 3, method = "GET", url = "https://b" } }
        DB.global_data.current_response_pos = 1
        CONFIG.options.default_view = "body"

        local kulala = scratch({ "" }, GLOBALS.UI_ID)
        local float =
          vim.api.nvim_open_win(kulala, false, { relative = "editor", row = 1, col = 1, width = 10, height = 3 })
        table.insert(windows, float)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })

        Ui.keymap_enter()
        assert.are.equal(3, vim.api.nvim_win_get_cursor(0)[1])
        assert.is_false(vim.api.nvim_win_is_valid(float))
      end
    )
  end)

  describe("toggle_headers", function()
    it("switches the default view from headers to body and opens it", function()
      CONFIG.options.default_view = "headers"
      local opened = 0
      stub(Ui, "open_default_view", function()
        opened = opened + 1
      end)

      Ui.toggle_headers()
      assert.are.equal("body", CONFIG.options.default_view)
      assert.are.equal(1, opened)
    end)
  end)

  describe("toggle_display_mode", function()
    it("switches a floating kulala window to a split and reopens it", function()
      CONFIG.options.display_mode = "float"
      local closed, opened = 0, 0
      stub(Ui, "close_kulala_buffer", function()
        closed = closed + 1
      end)
      stub(Ui, "open_default_view", function()
        opened = opened + 1
      end)

      Ui.toggle_display_mode()
      assert.are.equal("split", CONFIG.options.display_mode)
      assert.are.equal(1, closed)
      assert.are.equal(1, opened)
    end)
  end)

  describe("show_help", function()
    it("shows the title and one line for each keymap in a markdown float", function()
      CONFIG.options.kulala_keymaps = { ["Close window"] = { "q" }, ["Send request"] = { "<CR>" } }
      local shown
      stub(Float, "create", function(help, opts)
        shown = { help = help, opts = opts }
        return {}
      end)

      Ui.show_help()
      assert.are.equal("  Kulala Help", shown.help[1])
      assert.are.equal("  ===========", shown.help[2])
      assert.is_truthy(vim.tbl_contains(shown.help, "  - Close window: `q`"))
      assert.is_truthy(vim.tbl_contains(shown.help, "  - Send request: `<CR>`"))
      assert.are.equal("kulala_help", shown.opts.name)
      assert.are.equal("markdown", shown.opts.ft)
    end)
  end)
end)
