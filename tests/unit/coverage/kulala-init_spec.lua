-- Unit coverage for lua/kulala/init.lua: the public entry points that the plugin exposes and that the tests can reach
-- without a window. Each one hands its work to a module, which the test replaces with a stub.
local Augroups = require("kulala.augroups")
local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Kulala = require("kulala")
local UI = require("kulala.ui")

describe("kulala public entry points", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  it("passes the setup options to the configuration and then sets up the augroups", function()
    local config_setup = stub(Config, "setup")
    local augroups_setup = stub(Augroups, "setup")
    local options = { default_env = "dev" }

    Kulala.setup(options)

    assert.stub(config_setup).was_called_with(options)
    assert.stub(augroups_setup).was_called_with()
  end)

  it("shows the request statistics through the UI", function()
    local show_stats = stub(UI, "show_stats")

    Kulala.show_stats()

    assert.stub(show_stats).was_called_with(UI)
  end)

  it("reports the environment that the user selected, and the default one before any selection", function()
    Config.options.default_env = "dev"
    assert.is_same("dev", Kulala.get_selected_env())

    vim.g.kulala_selected_env = "prod"
    assert.is_same("prod", Kulala.get_selected_env())
  end)
end)
