local Config = require("kulala.config")

local assert = require("luassert")
local replace = require("test_helper.replace").replace

describe("kulala.config.defaults snacks picker layout", function()
  local saved_preload, saved_loaded

  before_each(function()
    saved_preload = package.preload["snacks.picker"]
    saved_loaded = package.loaded["snacks.picker"]
    package.loaded["snacks.picker"] = nil
  end)

  after_each(function()
    package.preload["snacks.picker"] = saved_preload
    package.loaded["snacks.picker"] = saved_loaded
  end)

  it("extends the snacks telescope layout with the Kulala overrides when snacks is installed", function()
    local requested = {}
    replace(package.preload, "snacks.picker", function()
      return {
        config = {
          layout = function(name)
            table.insert(requested, name)
            return { preset = name, layout = { box = "vertical", width = 0.5 } }
          end,
        },
      }
    end)

    local layout = Config.defaults.ui.pickers.snacks.layout()

    assert.same({ "telescope" }, requested)
    assert.is_true(layout.reverse)
    assert.equal("telescope", layout.preset)
    assert.equal("horizontal", layout.layout.box)
    assert.equal(0.8, layout.layout.width)
    assert.equal("preview", layout.layout[2].win)
    assert.equal(0.6, layout.layout[2].width)
  end)

  it("falls back to an empty layout when snacks is not installed", function()
    replace(package.preload, "snacks.picker", function()
      error("module 'snacks.picker' not found")
    end)

    assert.same({}, Config.defaults.ui.pickers.snacks.layout())
  end)
end)

describe("kulala.config.defaults XML formatter", function()
  local snapshot, saved_loaded

  before_each(function()
    snapshot = assert:snapshot()
    saved_loaded = package.loaded["kulala.config.defaults"]
    package.loaded["kulala.config.defaults"] = nil
  end)

  after_each(function()
    snapshot:revert()
    package.loaded["kulala.config.defaults"] = saved_loaded
  end)

  it("keeps the xmllint formatter for XML when xmllint is not installed", function()
    stub(vim.fn, "executable", 0)

    local defaults = require("kulala.config.defaults")

    assert.is_same({ "xmllint", "--format", "-" }, defaults.contenttypes["application/xml"].formatter)
  end)
end)
