-- End-to-end examples for specs/behaviours/cli-logging.feature. Each test runs the plugin's logger in a child Neovim
-- process, as a shell runs a script, and reads what the process prints and the status it exits with. The child loads
-- the plugin from this checkout, so the messages come from the real logger, not from a stand-in.
local cli = require("e2e.cli_helper")

local ROOT = vim.fn.fnamemodify(cli.CLI, ":h:h:h")

-- The probe script the child runs. Its first argument is the checkout, its second the debug setting as a Lua value.
local PROBE = [[
local root, debug_value = _G.arg[1], _G.arg[2]
vim.opt.rtp:prepend(root)
require("kulala.config").setup({ debug = load("return " .. debug_value)() })
local Logger = require("kulala.logger")
Logger.info("kulala info message")
Logger.warn("kulala warning message")
Logger.error("kulala error line one\nkulala error line two\nkulala error line three")
Logger.debug("parser started")
]]

---Runs the probe with the given debug setting and returns the child's result.
---@param debug_value string
---@return table
local function run_probe(debug_value)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local probe = dir .. "/probe.lua"
  vim.fn.writefile(vim.split(PROBE, "\n", { plain = true }), probe)
  local result = cli.run({ ROOT, debug_value }, { cli = probe })
  cli.cleanup(dir)
  assert.are.equal(0, result.code, result.text)
  return result
end

describe("end-to-end: message levels and error detail", function()
  -- @scenario specs/behaviours/cli-logging.feature: The debug level decides which message levels are shown
  it("shows no message at debug level 0", function()
    local result = run_probe("0")

    assert.is_nil(result.text:find("kulala info message", 1, true))
    assert.is_nil(result.text:find("kulala warning message", 1, true))
    assert.is_nil(result.text:find("kulala error line one", 1, true))
  end)

  -- @scenario specs/behaviours/cli-logging.feature: The debug level decides which message levels are shown
  it("shows the info message, the warning and the error at debug level 3", function()
    local result = run_probe("3")

    assert.is_truthy(result.text:find("kulala info message", 1, true))
    assert.is_truthy(result.text:find("kulala warning message", 1, true))
    assert.is_truthy(result.text:find("kulala error line one", 1, true))
  end)

  -- @scenario specs/behaviours/cli-logging.feature: An error shows only its first line unless the debug level is above 3
  it("shows only the first line of a three-line error at debug level 3", function()
    local result = run_probe("3")

    assert.is_truthy(result.text:find("kulala error line one", 1, true))
    assert.is_nil(result.text:find("kulala error line two", 1, true))
    assert.is_nil(result.text:find("kulala error line three", 1, true))
  end)

  -- @scenario specs/behaviours/cli-logging.feature: An error shows only its first line unless the debug level is above 3
  it("shows all three lines of the error at debug level 4", function()
    local result = run_probe("4")

    assert.is_truthy(result.text:find("kulala error line one", 1, true))
    assert.is_truthy(result.text:find("kulala error line two", 1, true))
    assert.is_truthy(result.text:find("kulala error line three", 1, true))
  end)

  -- @scenario specs/behaviours/cli-logging.feature: With debug set to true each debug message is shown with a time stamp
  it("shows the debug message with a time stamp in front of it when debug is true", function()
    local result = run_probe("true")

    assert.is_truthy(result.text:find("%[[%d%.]+%] parser started"), result.text)
  end)
end)
