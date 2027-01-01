local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local HEALTH = require("kulala.health")
local PARSER = require("kulala.config.parser")
local kulala = require("kulala")

local h = require("test_helper")

-- Real health checks on this machine: the operating system, the Neovim and Kulala versions, the tools on the PATH,
-- the runtime path that holds nvim-treesitter, and the real buffers and windows that the result view opens.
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

local function shows(report, level, text)
  ---@param line kulala.test.ReportLine
  return vim.iter(report.lines):any(function(line)
    return line.level == level and line.message:find(text, 1, true) ~= nil
  end)
end

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

describe("editor health and setup messages, integration", function()
  local snapshot, shown, saved_options, saved_ver, saved_news, saved_rtp, dir, curl, system

  local function shown_has(text)
    return vim.iter(shown):any(function(message)
      return tostring(message):find(text, 1, true) ~= nil
    end)
  end

  before_each(function()
    -- a result window left open by another spec is reused as it is, so its window options would not be applied here
    kulala.close()
    h.delete_all_bufs()
    snapshot = assert:snapshot()
    shown = {}
    stub(vim, "print", function(message)
      table.insert(shown, message)
    end)
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
    DB.global_data.responses = {}
    saved_ver = DB.settings.parser_ver
    saved_news = DB.settings.news_ver
    DB.settings.news_ver = GLOBALS.VERSION -- no update footer in the result window unless a test upgrades
    saved_rtp = vim.o.runtimepath
    dir = vim.fn.tempname() .. "-editor-health"
    vim.fn.mkdir(dir, "p")
    -- A request in this file never reaches the network: its response is stubbed, so the timing is the test's own.
    curl = h.Curl.stub { ["*"] = { body = "{}", headers = "HTTP/2 200" } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
  end)

  after_each(function()
    h.delete_all_bufs()
    system.reset()
    curl.reset()
    snapshot:revert()
    CONFIG.options = saved_options
    DB.settings.parser_ver = saved_ver
    DB.settings.news_ver = saved_news
    vim.o.runtimepath = saved_rtp
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/editor-health.feature: Health report lists the operating system, Neovim and Kulala versions
  it("reports this machine's operating system, Neovim and Kulala versions", function()
    local report = new_report()

    HEALTH.check(report)

    local uname, version = assert(vim.uv.os_uname()), vim.version()
    assert.is_true(shows(report, "info", "{OS} " .. uname.sysname .. " " .. uname.release))
    assert.is_true(
      shows(report, "info", ("{Neovim} version %d.%d.%d"):format(version.major, version.minor, version.patch))
    )
    assert.is_true(shows(report, "info", "{kulala.nvim} version " .. GLOBALS.VERSION))
  end)

  -- @scenario specs/behaviours/editor-health.feature: Health report lists each tool with its version or as not found
  it("lists the installed curl with its version and a missing grpcurl as not found", function()
    assert.is_same(1, vim.fn.executable("curl"))
    CONFIG.set { curl_path = "curl", grpcurl_path = dir .. "/no-such-grpcurl" }
    local report = new_report()

    HEALTH.check(report)

    assert.is_true(shows(report, "ok", "{cURL} found:"))
    assert.is_true(shows(report, "ok", "(version: "))
    assert.is_true(shows(report, "error", "{gRPCurl} not found"))
  end)

  -- @scenario specs/behaviours/editor-health.feature: Health report warns about content types that have no formatter
  it("warns that a configured content type has no formatter", function()
    CONFIG.set { contenttypes = { ["text/plain"] = { ft = "text" } } }
    local report = new_report()

    HEALTH.check(report)

    assert.is_true(shows(report, "warn", "{text/plain} formatter not found"))
  end)

  -- @scenario specs/behaviours/editor-health.feature: An http parser that cannot be installed shows an error
  it("shows an error when the kulala_http parser cannot be installed", function()
    -- The install step is the one boundary that this check stands in for: nvim-treesitter's installer fetches and
    -- compiles the parser, which needs the network. Its module is replaced by one whose install fails.
    DB.settings.parser_ver = "stale"
    local saved_parsers = package.loaded["nvim-treesitter.parsers"]
    local saved_install = package.loaded["nvim-treesitter.install"]
    package.loaded["nvim-treesitter.parsers"] = {
      get_parser_configs = function()
        return {}
      end,
      has_parser = function()
        return false
      end,
    }
    package.loaded["nvim-treesitter.install"] = { commands = { TSInstallSync = { ["run!"] = function() end } } }

    PARSER.set_kulala_parser()

    package.loaded["nvim-treesitter.parsers"] = saved_parsers
    package.loaded["nvim-treesitter.install"] = saved_install
    assert.is_true(shown_has("Failed to install kulala_http parser"))
  end)

  -- @scenario specs/behaviours/editor-health.feature: Missing nvim-treesitter shows a warning about HTTP highlighting
  it("warns that nvim-treesitter is needed when it is not on the runtime path", function()
    DB.settings.parser_ver = "stale"
    for _, path in ipairs(vim.api.nvim_list_runtime_paths()) do
      if path:find("nvim-treesitter", 1, true) then vim.opt.rtp:remove(path) end
    end
    local saved_loaded = {}
    for name, module in pairs(package.loaded) do
      if name:find("^nvim%-treesitter") then
        saved_loaded[name] = module
        package.loaded[name] = nil
      end
    end

    PARSER.set_kulala_parser()

    for name in pairs(package.loaded) do
      if name:find("^nvim%-treesitter") then package.loaded[name] = nil end
    end
    for name, module in pairs(saved_loaded) do
      package.loaded[name] = module
    end
    assert.is_true(
      shown_has("Nvim-treesitter not found. The kulala_http parser is required for syntax highlighting and formatting.")
    )
  end)

  -- @scenario specs/behaviours/editor-health.feature: A window or buffer option that fails is named in an error
  it("names the window option that failed when the result window opens", function()
    CONFIG.set { ui = { win_opts = { wo = { kulala_unknown_window_option = true } } } }
    local path = dir .. "/api/test.http"
    write_lines(path, { "GET https://api.example.com/status" })
    h.create_buf({ "GET https://api.example.com/status" }, path)
    DB.set_current_buffer()

    kulala.run()
    -- The error is reported when the result window opens, which comes after the response is saved: wait for the report.
    vim.wait(5000, function()
      return shown_has("Failed to set window option `kulala_unknown_window_option`")
    end, 10)

    assert.is_true(shown_has("Failed to set window option `kulala_unknown_window_option`"))
    kulala.close()
  end)
end)
