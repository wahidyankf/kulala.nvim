-- Plain unit spec for kulala.external_processing (coverage batch c): the shell that runs a stdin command, and the
-- malformed metatag. The shell probes and the process runner are doubled.
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local External = require("kulala.external_processing")
local Logger = require("kulala.logger")
local Shell = require("kulala.cmd.shell_utils")

describe("kulala.external_processing stdin commands", function()
  local runs, errors, available, snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    runs, errors, available = {}, {}, {}
    stub(Shell, "has_sh", function()
      return available.sh == true
    end)
    stub(Shell, "has_zsh", function()
      return available.zsh == true
    end)
    stub(Shell, "has_powershell", function()
      return available.powershell == true
    end)
    stub(Shell, "run", function(cmd, opts)
      table.insert(runs, { cmd = cmd, opts = opts })
      return { stdout = "command-output\n" }
    end)
    stub(Logger, "error", function(message)
      table.insert(errors, message)
    end)
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  it("runs the command through sh when sh is available", function()
    available = { sh = true }

    local output = External.stdin_cmd("printf hi", nil)

    assert.same({ "sh", "-c", "printf hi" }, runs[1].cmd)
    assert.equal("command-output", output)
  end)

  it("runs the command through zsh when sh is missing", function()
    available = { zsh = true }

    External.stdin_cmd("printf hi", nil)

    assert.same({ "zsh", "-c", "printf hi" }, runs[1].cmd)
  end)

  it("runs the command through PowerShell when only PowerShell is present", function()
    available = { powershell = true }

    External.stdin_cmd("Get-Date", nil)

    assert.same({ "powershell", "-Command", "Get-Date" }, runs[1].cmd)
  end)

  it("logs an error and returns nothing when no shell is present", function()
    assert.equal("", External.stdin_cmd("printf hi", nil))
    assert.same({ "env_stdin_cmd --> Shell not found: powershell, sh, or zsh." }, errors)
    assert.same({}, runs)
  end)

  it("stores the command output in the named environment variable", function()
    available = { sh = true }

    External.env_stdin_cmd("TOKEN printf hi", { body = "payload" })

    assert.equal("command-output", DB.find_unique("env").TOKEN)
    assert.equal("payload", runs[1].opts.stdin)
  end)

  it("logs a malformed metatag and stores nothing", function()
    available = { sh = true }

    assert.equal("", External.env_stdin_cmd("", nil))
    assert.same({ "env_stdin_cmd --> Malformed metatag" }, errors)
    assert.same({}, runs)
  end)
end)
