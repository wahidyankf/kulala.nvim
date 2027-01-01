-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOUBLES = require("unit.behaviours.doubles")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local HEALTH = require("kulala.health")
local PARSER = require("kulala.config.parser")
local UI = require("kulala.ui")
local replace = require("test_helper.replace").replace

-- Hermetic: the health report is a recorder, the tools are doubled by name (installed or not, with a fixed
-- --version output), the OS and the parser lookups are doubled, and the messages the user sees are captured
-- from vim.print. The real health, config, parser and logger code runs unchanged.
local TOOL_VERSIONS = {
  curl = "curl 8.5.0 (x86_64-pc-linux-gnu) libcurl/8.5.0\n",
}

local function new_report()
  local report = { lines = {} }
  local function recorder(level)
    return function(message)
      table.insert(report.lines, { level = level, message = message })
    end
  end
  report.start, report.info, report.ok = recorder("start"), recorder("info"), recorder("ok")
  report.warn, report.error = recorder("warn"), recorder("error")
  return report
end

-- Plain loops, not vim.iter: the hermetic helper refuses the first require of vim.iter inside a unit test.
local function shows(report, level, text)
  for _, line in ipairs(report.lines) do
    if line.level == level and line.message:find(text, 1, true) ~= nil then return true end
  end
  return false
end

local function message_shown(text)
  for _, message in ipairs(DOUBLES.messages) do
    if tostring(message):find(text, 1, true) ~= nil then return true end
  end
  return false
end

describe("Editor health and setup messages", function()
  local snapshot, installed, saved

  -- Lets the health check see these tools on the PATH; any other tool is missing.
  local function install_tools(names)
    installed = {}
    for _, name in ipairs(names) do
      installed[name] = true
    end
  end

  before_each(function()
    DOUBLES.install()
    snapshot = assert:snapshot()
    install_tools {}

    stub(vim.uv, "os_uname", function()
      return { sysname = "Linux", release = "6.8.0-test" }
    end)

    stub(FS, "command_exists", function(name)
      return installed[name] == true
    end)
    stub(FS, "command_path", function(name)
      return "/usr/bin/" .. name
    end)
    stub(vim, "system", function(cmd)
      local name = cmd[1]:match("[^/]+$")
      local stdout = TOOL_VERSIONS[name] or ""
      return {
        wait = function()
          return { stdout = stdout, stderr = "" }
        end,
      }
    end)

    saved = { ver = DB.settings.parser_ver, runtimepath = vim.o.runtimepath }
  end)

  after_each(function()
    DB.settings.parser_ver = saved.ver
    vim.o.runtimepath = saved.runtimepath
    package.preload["nvim-treesitter.parsers"] = nil
    snapshot:revert()
    DOUBLES.reset()
  end)

  -- Makes the parser setup see a parser version that differs from the plugin's, and no parser on any path.
  local function no_kulala_parser()
    DB.settings.parser_ver = "stale"
    stub(vim.treesitter.language, "inspect", function()
      return nil
    end)
    stub(vim.api, "nvim_get_runtime_file", function()
      return {}
    end)
    stub(vim.uv, "fs_stat", function()
      return nil
    end)
    stub(vim.fn, "stdpath", function()
      return "/unit/tmp/unit-data"
    end)
  end

  -- @scenario specs/behaviours/editor-health.feature: Health report lists the operating system, Neovim and Kulala versions
  it("lists the operating system, the Neovim version and the Kulala version", function()
    local report = new_report()

    HEALTH.check(report)

    local version = vim.version()
    assert.is_true(shows(report, "info", "{OS} Linux 6.8.0-test"))
    assert.is_true(
      shows(report, "info", ("{Neovim} version %d.%d.%d"):format(version.major, version.minor, version.patch))
    )
    assert.is_true(shows(report, "info", "{kulala.nvim} version " .. GLOBALS.VERSION))
  end)

  -- @scenario specs/behaviours/editor-health.feature: Health report lists each tool with its version or as not found
  it("lists curl with its version and grpcurl as not found", function()
    install_tools { "curl" }
    local report = new_report()

    HEALTH.check(report)

    assert.is_true(shows(report, "ok", "{cURL} found: /usr/bin/curl (version: 8.5.0)"))
    assert.is_true(shows(report, "error", "{gRPCurl} not found"))
  end)

  -- @scenario specs/behaviours/editor-health.feature: Health report warns about content types that have no formatter
  it("warns that a configured content type has no formatter", function()
    CONFIG.options.contenttypes = { ["text/plain"] = { ft = "text" } }
    local report = new_report()

    HEALTH.check(report)

    assert.is_true(shows(report, "warn", "{text/plain} formatter not found"))
  end)

  -- @scenario specs/behaviours/editor-health.feature: An http parser that cannot be installed shows an error
  it("shows an error when the kulala_http parser cannot be installed", function()
    CONFIG.options.debug = true
    no_kulala_parser()
    local parsers = {
      get_parser_configs = function()
        return {}
      end,
      has_parser = function()
        return false
      end,
    }
    local install = { commands = { TSInstallSync = { ["run!"] = function() end } } }
    local saved_parsers = package.loaded["nvim-treesitter.parsers"]
    local saved_install = package.loaded["nvim-treesitter.install"]
    package.loaded["nvim-treesitter.parsers"] = parsers
    package.loaded["nvim-treesitter.install"] = install

    -- set_kulala_parser runs when the plugin sets up, so this call is the path that reports the failure.
    PARSER.set_kulala_parser()

    package.loaded["nvim-treesitter.parsers"] = saved_parsers
    package.loaded["nvim-treesitter.install"] = saved_install
    assert.is_true(message_shown("Failed to install kulala_http parser"))
  end)

  -- @scenario specs/behaviours/editor-health.feature: Missing nvim-treesitter shows a warning about HTTP highlighting
  it("warns that nvim-treesitter is needed when it is missing", function()
    CONFIG.options.debug = true
    no_kulala_parser()
    package.loaded["nvim-treesitter.parsers"] = nil
    replace(package.preload, "nvim-treesitter.parsers", function()
      error("module 'nvim-treesitter.parsers' not found")
    end)

    PARSER.set_kulala_parser()

    assert.is_true(
      message_shown(
        "Nvim-treesitter not found. The kulala_http parser is required for syntax highlighting and formatting."
      )
    )
  end)

  -- @scenario specs/behaviours/editor-health.feature: Running a request before setup shows Kulala setup is not initialized
  it("shows that Kulala setup is not initialized when a request runs", function()
    CONFIG.options.initialized = nil

    UI:open_all()

    assert.is_true(message_shown("Kulala setup is not initialized. Check the config."))
    assert.are.same(0, #DOUBLES.sent)
  end)

  -- @scenario specs/behaviours/editor-health.feature: A window or buffer option that fails is named in an error
  it("names the window option that failed when the result window opens", function()
    CONFIG.options.initialized = true
    CONFIG.options.ui.win_opts.wo = { kulala_unknown_window_option = true }
    stub(vim.fn, "strftime", function()
      return "2023-11-14 22:13:20"
    end)
    DOUBLES.run { "GET https://api.example.com/status" }

    UI.show_body()

    assert.is_true(message_shown("Failed to set window option `kulala_unknown_window_option`"))
    UI.close_kulala_buffer()
  end)
end)
