-- Unit coverage for lua/kulala/config/keymaps.lua: the callbacks of the default keymaps and the merge of the LSP
-- keymaps from the configuration. Each callback forwards to a function of the plugin, which the test replaces with a
-- stub. The optional snacks and aerial plugins are replaced in package.loaded for one test.
local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Keymaps = require("kulala.config.keymaps")
local Kulala = require("kulala")

describe("default keymaps", function()
  local snapshot
  local saved_snacks, saved_aerial

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    saved_snacks, saved_aerial = package.loaded.snacks, package.loaded.aerial
  end)

  after_each(function()
    package.loaded.snacks, package.loaded.aerial = saved_snacks, saved_aerial
    snapshot:revert()
    D.reset()
  end)

  it("runs the plugin action behind each global keymap", function()
    local cases = {
      { "Close window", "close" },
      { "Send all requests", "run_all" },
      { "Replay the last request", "replay" },
      { "Find request", "search" },
      { "Show stats", "show_stats" },
      { "Clear globals", "scripts_clear_global" },
      { "Clear cached files", "clear_cached_files" },
    }

    for _, case in ipairs(cases) do
      local action = stub(Kulala, case[2])

      Keymaps.default_global_keymaps[case[1]][2]()

      assert.stub(action).was_called(1)
      action:revert()
    end
  end)

  it("opens the snacks symbol picker in the vscode layout when snacks is installed", function()
    local lsp_symbols = spy.new(function() end)
    package.loaded.snacks = { picker = { lsp_symbols = lsp_symbols } }

    Keymaps.default_lsp_keymaps["<leader>lv"][1]()

    assert.spy(lsp_symbols).was_called_with { layout = { preset = "vscode", preview = "main" } }
  end)

  it("toggles the aerial outline", function()
    local toggle = spy.new(function() end)
    package.loaded.aerial = { toggle = toggle }

    Keymaps.default_lsp_keymaps["<leader>lS"][1]()

    assert.spy(toggle).was_called(1)
  end)

  it("adds the LSP keymaps of the configuration to the defaults, with their descriptions", function()
    Config.options.lsp.keymaps = { ["<leader>lx"] = { "<cmd>Example<cr>", desc = "Example" } }

    local keymaps = Keymaps.get_lsp_keymaps()

    assert.is_same(
      { "<leader>lx", "<cmd>Example<cr>", desc = "Example" },
      vim.iter(keymaps):find(function(map)
        return map[1] == "<leader>lx"
      end)
    )
    assert.is_truthy(vim.iter(keymaps):find(function(map)
      return map[1] == "<leader>lv"
    end))
  end)
end)
