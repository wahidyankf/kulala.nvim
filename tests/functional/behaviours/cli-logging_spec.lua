-- Integration binding for cli-logging.feature: the messages go to the editor's real message history.
local CONFIG = require("kulala.config")
local Logger = require("kulala.logger")

-- Captured at load, before any spec stubs vim.print; the Logger writes through vim.print.
local real_print = vim.print

-- The text the editor shows: the message history, where vim.print writes.
local function shown()
  return vim.api.nvim_exec2("messages", { output = true }).output
end

local function has(text)
  return shown():find(text, 1, true) ~= nil
end

describe("Message levels and error detail (integration)", function()
  local saved_debug

  before_each(function()
    vim.print = real_print
    saved_debug = CONFIG.options.debug
    vim.cmd("messages clear")
  end)

  after_each(function()
    CONFIG.options.debug = saved_debug
  end)

  -- @scenario specs/behaviours/cli-logging.feature: The debug level decides which message levels are shown
  it("shows no message at debug level 0", function()
    CONFIG.options.debug = 0

    Logger.info("the info message")
    Logger.warn("the warning")
    Logger.error("the error")

    assert.is_false(has("the info message"))
    assert.is_false(has("the warning"))
    assert.is_false(has("the error"))
  end)

  -- @scenario specs/behaviours/cli-logging.feature: The debug level decides which message levels are shown
  it("shows the info message, the warning and the error at debug level 3", function()
    CONFIG.options.debug = 3

    Logger.info("the info message")
    Logger.warn("the warning")
    Logger.error("the error")

    assert.is_true(has("the info message"))
    assert.is_true(has("the warning"))
    assert.is_true(has("the error"))
  end)

  -- @scenario specs/behaviours/cli-logging.feature: An error shows only its first line unless the debug level is above 3
  it("shows only the first line of an error at debug level 3", function()
    CONFIG.options.debug = 3

    Logger.error("error line 1\nerror line 2\nerror line 3")

    assert.is_true(has("error line 1"))
    assert.is_false(has("error line 2"))
    assert.is_false(has("error line 3"))
  end)

  -- @scenario specs/behaviours/cli-logging.feature: An error shows only its first line unless the debug level is above 3
  it("shows all three lines of an error at debug level 4", function()
    CONFIG.options.debug = 4

    Logger.error("error line 1\nerror line 2\nerror line 3")

    assert.is_true(has("error line 1"))
    assert.is_true(has("error line 2"))
    assert.is_true(has("error line 3"))
  end)

  -- @scenario specs/behaviours/cli-logging.feature: With debug set to true each debug message is shown with a time stamp
  it("shows the debug message with a time stamp in front of it when debug is true", function()
    CONFIG.options.debug = true

    Logger.debug("parser started")

    assert.is_not_nil(shown():match("%[[%d%.]+%] parser started"), shown())
  end)
end)
