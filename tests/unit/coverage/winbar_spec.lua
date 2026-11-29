-- Unit coverage of kulala.ui.winbar: the pane that a winbar tab selects, and the keymap labels of the winbar.
local CONFIG = require("kulala.config")
local Ui = require("kulala.ui")
local Winbar = require("kulala.ui.winbar")

describe("kulala.ui.winbar", function()
  local snapshot, saved_options

  before_each(function()
    snapshot = assert:snapshot()
    saved_options = CONFIG.options
    CONFIG.options = vim.tbl_deep_extend("keep", vim.deepcopy(CONFIG.defaults), vim.deepcopy(CONFIG.defaults.ui))
  end)

  after_each(function()
    snapshot:revert()
    CONFIG.options = saved_options
  end)

  -- Replaces each named view of the UI with a double that records the view it was asked for.
  local function record_views(names)
    local shown = {}
    for _, name in ipairs(names) do
      stub(Ui, name, function()
        table.insert(shown, name)
      end)
    end
    return shown
  end

  describe("select_winbar_tab", function()
    it("shows the body for the first pane of the winbar", function()
      local shown = record_views { "show_body", "show_headers" }

      Winbar.select_winbar_tab(1)
      assert.are.same({ "show_body" }, shown)
    end)

    it("shows the headers for the second pane of the winbar", function()
      local shown = record_views { "show_body", "show_headers" }

      Winbar.select_winbar_tab(2)
      assert.are.same({ "show_headers" }, shown)
    end)
  end)

  describe("toggle_winbar_tab", function()
    local function winbar_of(win)
      return vim.api.nvim_get_option_value("winbar", { win = win })
    end

    it("shows each pane label with the keymap that the document defines for it", function()
      local buf = vim.api.nvim_get_current_buf()
      local win = vim.api.nvim_get_current_win()
      CONFIG.options.kulala_keymaps = { ["Show body"] = { "<C-x>" } }

      Winbar.toggle_winbar_tab(buf, win, "body")
      assert.is_truthy(winbar_of(win):find("(<C-x>)", 1, true))
    end)

    it("leaves the keymap out of the labels when the winbar labels do not show keymaps", function()
      local buf = vim.api.nvim_get_current_buf()
      local win = vim.api.nvim_get_current_win()
      CONFIG.options.kulala_keymaps = { ["Show body"] = { "<C-x>" } }
      CONFIG.options.ui.winbar_labels_keymaps = false

      Winbar.toggle_winbar_tab(buf, win, "body")
      assert.is_nil(winbar_of(win):find("(<C-x>)", 1, true))
    end)
  end)
end)
