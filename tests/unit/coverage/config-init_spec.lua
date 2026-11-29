local Config = require("kulala.config")
local Keymaps = require("kulala.config.keymaps")
local Parser = require("kulala.config.parser")

local assert = require("luassert")

describe("kulala.config setup with signcolumn icons", function()
  local snapshot, saved_options, saved_user_config, pristine_contenttypes

  before_each(function()
    snapshot = assert:snapshot()
    saved_options, saved_user_config = Config.options, Config.user_config
    pristine_contenttypes = vim.deepcopy(Config.defaults.contenttypes)
    stub(Parser, "set_kulala_parser")
    stub(Keymaps, "setup_global_keymaps", function()
      return {}, {}
    end)
    stub(vim.api, "nvim_set_hl")
  end)

  after_each(function()
    snapshot:revert()
    Config.defaults.contenttypes = pristine_contenttypes
    Config.options, Config.user_config = saved_options, saved_user_config
    pcall(vim.api.nvim_del_augroup_by_name, "Kulala filetype setup")
  end)

  it("defines the kulala signs from the inlay icons and the highlight options", function()
    local defined = {}
    stub(vim.fn, "sign_define", function(definitions)
      defined = definitions
    end)

    Config.setup { show_icons = "signcolumn" }

    local inlay, icons = Config.get().icons.inlay, Config.get().ui.icons
    assert.same({
      { name = "kulala.done", text = inlay.done, texthl = icons.doneHighlight },
      { name = "kulala.error", text = inlay.error, texthl = icons.errorHighlight },
      { name = "kulala.loading", text = inlay.loading, texthl = icons.loadingHighlight },
      { name = "kulala.space", text = " " },
    }, defined)
  end)

  it("keeps setup going when the signs cannot be defined", function()
    stub(vim.fn, "sign_define", function()
      error("E255: sign_define failed")
    end)

    local options = Config.setup { show_icons = "signcolumn" }

    assert.is_true(options.initialized)
  end)

  it("defines no signs for another show_icons mode", function()
    local defined = stub(vim.fn, "sign_define")

    Config.setup { show_icons = "on_request" }

    assert.stub(defined).was.not_called()
  end)

  it("gives each setup its own copy of the nested defaults", function()
    Config.setup {}
    Config.get().contenttypes["application/json"].ft = "changed by an earlier setup"

    Config.setup {}

    assert.equal("json", Config.get().contenttypes["application/json"].ft)
    assert.equal("json", Config.defaults.contenttypes["application/json"].ft)
  end)
end)
