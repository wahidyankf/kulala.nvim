-- Unit coverage for lua/kulala/health.lua: the formatter lines of the health report. The health object records what it is
-- told, and the executable check is a double, so no tool process starts.
local Health = require("kulala.health")

describe("kulala.health formatter lines", function()
  local snapshot, report

  local function recorder()
    local health = {}
    for _, kind in ipairs { "start", "info", "ok", "warn", "error" } do
      health[kind] = function(message)
        table.insert(report, { kind = kind, message = message })
      end
    end
    return health
  end

  local function reported(kind, message)
    ---@param entry kulala.test.ReportCall
    return vim.iter(report):any(function(entry)
      return entry.kind == kind and entry.message == message
    end)
  end

  before_each(function()
    snapshot = assert:snapshot()
    report = {}
    stub(vim.uv, "os_uname", { sysname = "Linux", release = "6.0.0" })
  end)

  after_each(function()
    snapshot:revert()
  end)

  it("warns that the formatter of a content type is not found when its program is not installed", function()
    stub(vim.fn, "executable", 0)

    Health.check(recorder())

    assert.is_true(reported("warn", "{application/xml} formatter not found"))
    assert.is_false(reported("ok", "{application/xml} formatter: xmllint --format -"))
  end)

  it("reports the formatter of a content type whose program is installed", function()
    stub(vim.fn, "executable", function(name)
      return name == "xmllint" and 1 or 0
    end)

    Health.check(recorder())

    assert.is_true(reported("ok", "{application/xml} formatter: xmllint --format -"))
  end)
end)
