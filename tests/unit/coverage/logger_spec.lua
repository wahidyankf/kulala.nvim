local Config = require("kulala.config")
local Std = require("unit.coverage.stdlib_doubles")

local assert = require("luassert")

describe("kulala.logger", function()
  local snapshot, saved_options, saved_module, Logger, printed, gui_running

  before_each(function()
    snapshot = assert:snapshot()
    saved_options = Config.options
    Config.options = vim.deepcopy(saved_options)
    printed, gui_running = {}, 0

    -- A fresh logger, so a stub that another spec left on the shared module cannot reach these tests.
    saved_module = package.loaded["kulala.logger"]
    package.loaded["kulala.logger"] = nil
    Logger = require("kulala.logger")

    stub(vim, "print", function(message)
      table.insert(printed, message)
    end)
    stub(vim.fn, "has", function(feature)
      if feature == "gui_running" then return gui_running end
      return 0
    end)
    stub(vim.uv, "hrtime", function()
      return 1234567890
    end)
  end)

  after_each(function()
    snapshot:revert()
    Std.restore()
    Config.options = saved_options
    package.loaded["kulala.logger"] = saved_module
  end)

  describe("log", function()
    it("prints the message when no GUI is running", function()
      Logger.log("hello")

      assert.same({ "hello" }, printed)
    end)

    it("notifies at once, with the kulala title and the INFO level by default, when a GUI runs", function()
      gui_running = 1
      local notified = {}
      stub(vim, "notify", function(message, level, opts)
        table.insert(notified, { message, level, opts })
      end)

      Logger.log("ready")

      assert.same({ { "ready", vim.log.levels.INFO, { title = "kulala" } } }, notified)
    end)

    it("hands the notification to the main loop when it is called from a fast event", function()
      gui_running = 1
      local notified, scheduled = {}, {}
      stub(vim, "in_fast_event", function()
        return true
      end)
      stub(vim, "schedule", function(callback)
        table.insert(scheduled, callback)
      end)
      stub(vim, "notify", function(message, level, opts)
        table.insert(notified, { message, level, opts })
      end)

      Logger.log("from a callback", vim.log.levels.WARN, { title = "custom" })
      assert.same({}, notified)

      for _, callback in ipairs(scheduled) do
        callback()
      end

      assert.same({ { "from a callback", vim.log.levels.WARN, { title = "custom" } } }, notified)
    end)

    it("hands a fast-event message to the main loop in an interactive editor, not to stdout", function()
      local scheduled = {}
      stub(Logger, "headless", false)
      stub(Logger, "write_stdout")
      stub(vim, "in_fast_event", function()
        return true
      end)
      stub(vim, "schedule", function(callback)
        table.insert(scheduled, callback)
      end)

      Logger.log("from a process exit")

      assert.stub(Logger.write_stdout).was_not_called()
      assert.same({}, printed)
      assert.equal(1, #scheduled)
      scheduled[1]()
      assert.same({ "from a process exit" }, printed)
    end)

    it("writes a fast-event message to stdout at once in a headless run", function()
      local scheduled = {}
      stub(Logger, "headless", true)
      stub(Logger, "write_stdout")
      stub(vim, "in_fast_event", function()
        return true
      end)
      stub(vim, "schedule", function(callback)
        table.insert(scheduled, callback)
      end)

      Logger.log("exit code 0")

      assert.stub(Logger.write_stdout).was_called_with("exit code 0")
      assert.same({}, scheduled)
      assert.same({}, printed)
    end)

    it("reads the process arguments to tell a headless run from an interactive one", function()
      Std.replace(vim, "v", { argv = { "nvim", "--headless", "-l", "script.lua" } })
      assert.is_true(Logger.headless())

      Std.replace(vim, "v", { argv = { "nvim", "README.md" } })
      assert.is_false(Logger.headless())
    end)
  end)

  describe("the debug option", function()
    local cases = {
      { option = nil, expected = {} },
      { option = 1, expected = { "E" } },
      { option = 2, expected = { "W", "E" } },
      { option = false, expected = { "I", "W", "E" } },
      { option = true, expected = { "I", "W", "[1234.56] D", "E" } },
    }

    for _, case in ipairs(cases) do
      it("prints the messages that level " .. tostring(case.option) .. " enables", function()
        Config.options.debug = case.option

        Logger.info("I")
        Logger.warn("W")
        Logger.debug("D")
        Logger.error("E")

        assert.same(case.expected, printed)
      end)
    end

    it("prints the message with the calling frames at debug level 4", function()
      Config.options.debug = true

      Logger.trace("boom")

      assert.equal(1, #printed)
      assert.is_not_nil(printed[1]:find("[1234.56] boom\nTRACE:", 1, true))
      assert.is_not_nil(printed[1]:find("A = ", 1, true))
      assert.is_nil(printed[1]:find("pcall", 1, true))
    end)

    it("prints a message that has fewer lines than the count it is given, without an error", function()
      Config.options.debug = 1

      assert.has_no.errors(function()
        Logger.error("only one line", 3, {})
      end)

      assert.is_not_nil(printed[1]:find("only one line", 1, true))
    end)

    it("prints nothing for a trace below debug level 4", function()
      Config.options.debug = false

      Logger.trace("boom")

      assert.same({}, printed)
    end)
  end)
end)
