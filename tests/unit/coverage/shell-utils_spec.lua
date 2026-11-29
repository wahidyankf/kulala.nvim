-- Plain unit spec for kulala.cmd.shell_utils (coverage batch c): the cached executable checks.
-- Loads a fresh copy of the module, so that its own cache starts empty. The shared copy is put back afterwards.
local function fresh_shell()
  local name = "kulala.cmd.shell_utils"
  local shared = package.loaded[name]
  package.loaded[name] = nil
  local fresh = require(name)
  package.loaded[name] = shared
  return fresh
end

describe("kulala.cmd.shell_utils cached executable checks", function()
  it("keeps the PowerShell answer for later calls", function()
    local shell = fresh_shell()
    local asked = {}
    stub(shell, "has_command", function(cmd)
      table.insert(asked, cmd)
      return true
    end)

    assert.is_true(shell.has_powershell())
    assert.is_true(shell.has_powershell())
    assert.same({ "powershell" }, asked)
  end)

  it("keeps a negative PowerShell answer for later calls", function()
    local shell = fresh_shell()
    local asked = {}
    stub(shell, "has_command", function(cmd)
      table.insert(asked, cmd)
      return false
    end)

    assert.is_false(shell.has_powershell())
    assert.is_false(shell.has_powershell())
    assert.same({ "powershell" }, asked)
  end)

  it("asks for zsh once and keeps the answer", function()
    local shell = fresh_shell()
    local asked = {}
    stub(shell, "has_command", function(cmd)
      table.insert(asked, cmd)
      return true
    end)

    assert.is_true(shell.has_zsh())
    assert.is_true(shell.has_zsh())
    assert.same({ "zsh" }, asked)
  end)
end)
