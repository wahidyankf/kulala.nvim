-- Unit binding for cli-logging.feature.
-- Hermetic: the messages go to the editor's message line, which the doubles record. The debug setting is set per test,
-- and the monotonic clock behind the time stamp is a fixed value.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Logger = require("kulala.logger")

describe("Message levels and error detail (unit)", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    CONFIG.get().initialized = true
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  local LEVEL_CASES = {
    { debug = 0, label = "no message", shown = {} },
    {
      debug = 3,
      label = "the info, warning and error messages",
      shown = { "the info message", "the warning", "the error" },
    },
  }

  for _, case in ipairs(LEVEL_CASES) do
    -- @scenario specs/behaviours/cli-logging.feature: The debug level decides which message levels are shown
    it("shows " .. case.label .. " at debug level " .. case.debug, function()
      CONFIG.options.debug = case.debug

      Logger.info("the info message")
      Logger.warn("the warning")
      Logger.error("the error")

      assert.same(case.shown, D.messages)
    end)
  end

  local DETAIL_CASES = {
    { debug = 3, label = "only the first line", shown = { "error line 1" } },
    { debug = 4, label = "all three lines", shown = { "error line 1\nerror line 2\nerror line 3" } },
  }

  for _, case in ipairs(DETAIL_CASES) do
    -- @scenario specs/behaviours/cli-logging.feature: An error shows only its first line unless the debug level is above 3
    it("shows " .. case.label .. " of an error at debug level " .. case.debug, function()
      CONFIG.options.debug = case.debug

      Logger.error("error line 1\nerror line 2\nerror line 3")

      assert.same(case.shown, D.messages)
    end)
  end

  -- @scenario specs/behaviours/cli-logging.feature: With debug set to true each debug message is shown with a time stamp
  it("shows a debug message with a time stamp in front of it when debug is true", function()
    stub(vim.uv, "hrtime", function()
      return 1500000000
    end)
    CONFIG.options.debug = true

    Logger.debug("parser started")

    assert.same({ "[1500] parser started" }, D.messages)
    assert.is_true(D.messages[1]:match("^%[[%d%.]+%] parser started$") ~= nil)
  end)
end)
