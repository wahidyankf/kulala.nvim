-- Unit coverage for lua/kulala/db/init.lua: the global data and the settings file that the module creates when it
-- loads. The settings file is an in-memory file, and the module is loaded again for one test with the old copy put
-- back.
local D = require("unit.behaviours.doubles")
local Db = require("kulala.db")
local Globals = require("kulala.globals")

describe("db global data and settings", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  it("returns the global data table itself from global_find_many", function()
    assert.is_true(rawequal(Db.global_find_many(), Db.global_data))
  end)

  it("creates an empty settings file when none exists, as the module loads", function()
    local loaded = package.loaded["kulala.db"]
    package.loaded["kulala.db"] = nil

    local ok, reloaded = pcall(require, "kulala.db")
    package.loaded["kulala.db"] = loaded

    assert.is_true(ok, tostring(reloaded))
    assert.is_same(vim.json.encode {}, D.files[Globals.SETTINGS_FILE])
    assert.is_table(reloaded.settings)
  end)
end)
