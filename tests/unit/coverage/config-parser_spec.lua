local Db = require("kulala.db")
local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")
local Parser = require("kulala.config.parser")

local assert = require("luassert")
local replace = require("test_helper.replace").replace

local MODULES = { "nvim-treesitter", "nvim-treesitter.config", "nvim-treesitter.configs", "nvim-treesitter.parsers" }
local DATA_DIR = "/unit/tmp/swe-cov-a/data"
local MASTER_DIR = "/unit/tmp/swe-cov-a/master"
local INSTALL_ERROR =
  "Failed to install kulala_http parser. Please check your nvim-treesitter setup or install by other means."

describe("kulala.config.parser", function()
  local snapshot, saved_loaded, saved_preload, saved_rtp, saved_version
  local write, register, error_log, warn_log
  local inspect_result, stat_paths, created_autocmds

  before_each(function()
    snapshot = assert:snapshot()
    saved_loaded, saved_preload = {}, {}
    for _, name in ipairs(MODULES) do
      saved_loaded[name] = package.loaded[name]
      saved_preload[name] = package.preload[name]
      package.loaded[name] = nil
      package.preload[name] = nil
    end
    saved_rtp = vim.o.runtimepath
    saved_version = Db.settings.parser_ver
    Db.settings.parser_ver = nil

    inspect_result, stat_paths, created_autocmds = {}, {}, {}
    stub(Fs, "read_json", function()
      return { metadata = { version = "1.2.3" } }
    end)
    write = stub(Db.settings, "write")
    register = stub(vim.treesitter.language, "register")
    stub(vim.treesitter.language, "inspect", function()
      return inspect_result
    end)
    stub(vim.api, "nvim_get_runtime_file", function()
      return {}
    end)
    error_log = stub(Logger, "error")
    warn_log = stub(Logger, "warn")

    replace(vim.fn, "stdpath", function()
      return DATA_DIR
    end)
    stub(vim.uv, "fs_stat", function(path)
      table.insert(stat_paths, path)
      return nil
    end)
  end)

  after_each(function()
    snapshot:revert()
    for _, autocmd in ipairs(created_autocmds) do
      pcall(vim.api.nvim_del_autocmd, autocmd)
    end
    for _, name in ipairs(MODULES) do
      package.loaded[name] = saved_loaded[name]
      package.preload[name] = saved_preload[name]
    end
    vim.o.runtimepath = saved_rtp
    Db.settings.parser_ver = saved_version
  end)

  local function install_with(installed, parsers)
    package.loaded["nvim-treesitter.parsers"] = parsers or {}
    package.loaded["nvim-treesitter.config"] = {
      get_installed = function()
        return installed
      end,
    }
    package.loaded["nvim-treesitter"] = {
      install = function()
        return {
          wait = function() end,
        }
      end,
    }
  end

  local function tsupdate_ids()
    local ids = {}
    for _, autocmd in ipairs(vim.api.nvim_get_autocmds { event = "User", pattern = "TSUpdate" }) do
      ids[autocmd.id] = true
    end
    return ids
  end

  it("installs through the main nvim-treesitter branch and records the parser version it installed", function()
    local parsers, installs, waits = {}, {}, {}
    package.loaded["nvim-treesitter"] = {
      install = function(names)
        table.insert(installs, names)
        return {
          wait = function(_, ms)
            table.insert(waits, ms)
          end,
        }
      end,
    }
    package.loaded["nvim-treesitter.parsers"] = parsers
    package.loaded["nvim-treesitter.config"] = {
      get_installed = function()
        return { "kulala_http" }
      end,
    }

    Parser.set_kulala_parser()

    assert.same({ { "kulala_http" } }, installs)
    assert.same({ 10000 }, waits)
    assert.same({
      path = Fs.get_plugin_path { "..", "tree-sitter" },
      generate = false,
      generate_from_json = false,
      queries = "queries/kulala_http",
    }, parsers.kulala_http.install_info)
    assert.stub(write).was.called_with(Db.settings, { parser_ver = "1.2.3" })
    assert.stub(register).was.called_with("kulala_http", { "http", "rest" })
    assert.equal(DATA_DIR .. "/site", vim.opt.rtp:get()[1])
  end)

  it("reports the install error when nvim-treesitter does not list the parser as installed", function()
    install_with {}

    Parser.set_kulala_parser()

    assert.stub(error_log).was.called_with(INSTALL_ERROR)
    assert.stub(register).was.not_called()
    assert.stub(write).was.not_called()
  end)

  it("registers the parser config again when nvim-treesitter announces an update", function()
    local parsers = {}
    install_with({ "kulala_http" }, parsers)
    local before = tsupdate_ids()

    Parser.set_kulala_parser()
    for id in pairs(tsupdate_ids()) do
      if not before[id] then table.insert(created_autocmds, id) end
    end
    parsers.kulala_http = nil

    vim.api.nvim_exec_autocmds("User", { pattern = "TSUpdate" })

    assert.is_table(parsers.kulala_http)
    assert.equal("queries/kulala_http", parsers.kulala_http.install_info.queries)
  end)

  it("looks in the nvim-treesitter master install directory and warns when nvim-treesitter is missing", function()
    package.loaded["nvim-treesitter.configs"] = {
      get_parser_install_dir = function()
        return MASTER_DIR
      end,
    }
    replace(package.preload, "nvim-treesitter.parsers", function()
      error("module 'nvim-treesitter.parsers' not found")
    end)

    Parser.set_kulala_parser()

    assert.is_true(vim.tbl_contains(stat_paths, MASTER_DIR .. "/kulala_http.so"))
    assert.stub(warn_log).was.called(1)
  end)

  it("keeps an installed parser whose recorded version is current, without writing", function()
    Db.settings.parser_ver = "1.2.3"
    inspect_result = { kulala_http = {} }

    Parser.set_kulala_parser()

    assert.stub(register).was.called_with("kulala_http", { "http", "rest" })
    assert.stub(write).was.not_called()
  end)

  it("records the new version of a parser that is already present but out of date", function()
    Db.settings.parser_ver = "0.0.1"
    inspect_result = { kulala_http = {} }

    Parser.set_kulala_parser()

    assert.stub(write).was.called_with(Db.settings, { parser_ver = "1.2.3" })
    assert.stub(register).was.called_with("kulala_http", { "http", "rest" })
  end)
end)
