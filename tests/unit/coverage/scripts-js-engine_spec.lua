-- Plain unit spec for kulala.parser.scripts.engines.javascript (coverage batch c): the dependency install that a test
-- waits for, and a script file that cannot be read. The file system, the process runner, the progress window and the
-- settings write are doubled with stubs, so no file or process is touched.
local Config = require("kulala.config")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local Float = require("kulala.ui.float")
local JS = require("kulala.parser.scripts.engines.javascript")
local Logger = require("kulala.logger")
local Shell = require("kulala.cmd.shell_utils")
-- Loaded before any test: the install requires it, and the hermetic helper refuses a module first read during a test.
require("kulala.cmd")

describe("kulala.parser.scripts.engines.javascript dependencies and script files", function()
  local saved, snapshot

  before_each(function()
    snapshot = assert:snapshot()
    saved = {
      executables = JS.executables,
      session = DB.session.js_build_ver_repo,
      settings = DB.settings.js_build_ver_local,
      scripts = Config.options.scripts,
    }
    Config.options.scripts = {
      node_path_resolver = function()
        return "/unit/node_modules"
      end,
    }
    JS.executables = {
      node = { exists = true, path = "/unit/bin/node" },
      npm = { exists = true, path = "/unit/bin/npm" },
    }
    vim.g.kulala_js_installing = nil
  end)

  after_each(function()
    snapshot:revert()
    JS.executables = saved.executables
    DB.session.js_build_ver_repo = saved.session
    DB.settings.js_build_ver_local = saved.settings
    Config.options.scripts = saved.scripts
    vim.g.kulala_js_installing = nil
  end)

  it("waits for the install and the build when asked to, then reports the install", function()
    DB.session.js_build_ver_repo = "2.0.0"
    DB.settings.js_build_ver_local = "1.0.0"
    local commands, infos, copies = {}, {}, 0

    stub(FS, "copy_dir", function()
      copies = copies + 1
    end)
    stub(FS, "write_json", function()
      return true
    end)
    stub(Logger, "info", function(message)
      table.insert(infos, message)
    end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function() end,
      }
    end)
    stub(Shell, "run", function(cmd, _, on_exit)
      table.insert(commands, cmd)
      return {
        wait = function()
          on_exit()
          return {}
        end,
      }
    end)

    local status = JS.install_dependencies(true)
    vim.wait(1000, function()
      return vim.g.kulala_js_installing == false
    end, 5)

    assert.is_false(status)
    assert.equal(1, copies)
    assert.equal("clean-install", commands[1][2])
    assert.same({ "/unit/bin/npm", "run", "build" }, { commands[2][1], commands[2][2], commands[2][3] })
    assert.equal("2.0.0", DB.settings.js_build_ver_local)
    assert.same({ "Javascript dependencies not found or are out of date.", "Javascript dependencies installed" }, infos)
  end)

  it("logs an external script that cannot be read and runs the phase without it", function()
    DB.session.js_build_ver_repo = "2.0.0"
    DB.settings.js_build_ver_local = "2.0.0"
    local errors, runs, files = {}, {}, {}

    stub(FS, "file_exists", function(path)
      return path ~= "/unit/missing.js"
    end)
    stub(FS, "read_file", function()
      return "base"
    end)
    stub(FS, "get_uuid", function()
      return "u1"
    end)
    stub(FS, "get_current_buffer_dir", function()
      return "/unit/project"
    end)
    stub(FS, "get_request_scripts_dir", function()
      return "/unit/request_scripts"
    end)
    stub(FS, "write_file", function(path, content)
      files[path] = content
      return true
    end)
    stub(Logger, "error", function(message)
      table.insert(errors, message)
    end)
    stub(vim, "system", function(cmd)
      table.insert(runs, cmd)
      return {
        wait = function()
          return { code = 0, stdout = "", stderr = "" }
        end,
      }
    end)

    local status = JS.run("pre_request", { inline = {}, files = { "/unit/missing.js" }, priority = "files" })

    assert.is_true(status)
    assert.same({ "Could not read the pre_request script: /unit/missing.js" }, errors)
    assert.equal("/unit/bin/node", runs[1][1])
    local written = {}
    for _, content in pairs(files) do
      table.insert(written, content)
    end
    assert.same({ "base\n" }, written)
  end)
end)
