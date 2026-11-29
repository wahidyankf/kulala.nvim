-- Plain unit spec for kulala.formatter (coverage batch c): the JSON and HTML formatters that the configured content
-- types select. The formatter process is doubled, so the test sees the command line and the text sent to it.
local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Formatter = require("kulala.formatter")
local Shell = require("kulala.cmd.shell_utils")

describe("kulala.formatter JSON and HTML content types", function()
  local runs, snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    runs = {}
    stub(Shell, "run", function(cmd, opts)
      table.insert(runs, { cmd = cmd, opts = opts })
      return { code = 0, stdout = "formatted", stderr = "" }
    end)
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  it("formats a JSON table with the configured command, sorting its keys by default", function()
    Config.options.contenttypes["application/json"].formatter = { "jq", "." }

    local output = Formatter.json { b = 1, a = 2 }

    assert.equal("formatted", output)
    assert.same({ "jq", "--sort-keys", "." }, runs[1].cmd)
    assert.equal(vim.json.encode { b = 1, a = 2 }, runs[1].opts.stdin)
  end)

  it("formats JSON text without sorting when sorting is turned off", function()
    Config.options.contenttypes["application/json"].formatter = { "jq", "." }

    Formatter.json('{"b":1}', { sort = false })

    assert.same({ "jq", "." }, runs[1].cmd)
    assert.equal('{"b":1}', runs[1].opts.stdin)
  end)

  it("returns JSON unchanged when no JSON formatter is configured", function()
    Config.options.contenttypes["application/json"].formatter = nil

    assert.equal('{"b":1}', Formatter.json('{"b":1}'))
    assert.same({}, runs)
  end)

  it("formats HTML with the configured command", function()
    Config.options.contenttypes["application/html"] = { ft = "html", formatter = { "tidy", "-i" } }

    assert.equal("formatted", Formatter.html("<p>x</p>"))
    assert.same({ "tidy", "-i" }, runs[1].cmd)
    assert.equal("<p>x</p>", runs[1].opts.stdin)
  end)

  it("returns HTML unchanged when no HTML formatter is configured", function()
    Config.options.contenttypes["application/html"] = nil

    assert.equal("<p>x</p>", Formatter.html("<p>x</p>"))
    assert.same({}, runs)
  end)
end)
