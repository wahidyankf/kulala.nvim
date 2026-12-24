-- Plain unit spec for kulala.parser.scripts.engines.javascript (coverage batch c): the dependency install that a test
-- waits for, and a script file that cannot be read. The file system, the process runner, the progress window and the
-- settings write are doubled with stubs, so no file or process is touched.
local Cmd = require("kulala.cmd")
local Config = require("kulala.config")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local Float = require("kulala.ui.float")
local JS = require("kulala.parser.scripts.engines.javascript")
local Logger = require("kulala.logger")
local Shell = require("kulala.cmd.shell_utils")
-- The paths are read when the spec loads: a test cannot read the file system, so the stdpath is read here.
local BUILD_DIR = FS.get_tmp_scripts_build_dir()
local ENGINE_LIB_DIR = FS.join_paths(FS.get_scripts_dir(), "engines", "javascript", "lib")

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
      pnpm = { exists = true, path = "/unit/bin/pnpm" },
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

    stub(FS, "delete_dir", function()
      return true
    end)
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
    assert.equal("install", commands[1][4])
    assert.same({ "/unit/bin/pnpm", "run", "build" }, { commands[2][1], commands[2][4], commands[2][5] })
    assert.equal("2.0.0", DB.settings.js_build_ver_local)
    assert.same({ "Javascript dependencies not found or are out of date.", "Javascript dependencies installed" }, infos)
  end)

  it("clears the build directory before the engine sources are copied over it", function()
    DB.session.js_build_ver_repo = "2.0.0"
    DB.settings.js_build_ver_local = "1.0.0"
    local order = {}

    stub(FS, "delete_dir", function(dir)
      table.insert(order, "delete " .. dir)
      return true
    end)
    stub(FS, "copy_dir", function(source, destination)
      table.insert(order, "copy " .. source .. " -> " .. destination)
    end)
    stub(FS, "write_json", function()
      return true
    end)
    stub(Logger, "info", function() end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function() end,
      }
    end)
    stub(Shell, "run", function(_, _, on_exit)
      return {
        wait = function()
          on_exit()
          return {}
        end,
      }
    end)

    JS.install_dependencies(true)
    vim.wait(1000, function()
      return vim.g.kulala_js_installing == false
    end, 5)

    assert.same({ "delete " .. BUILD_DIR, "copy " .. ENGINE_LIB_DIR .. " -> " .. BUILD_DIR }, order)
  end)

  it("releases the engine and clears the paused queue when the build fails", function()
    DB.session.js_build_ver_repo = "2.0.0"
    DB.settings.js_build_ver_local = "1.0.0"
    local hidden = 0
    Cmd.queue:reset()
    Cmd.queue:add({ request = {} }, function() end)

    stub(FS, "delete_dir", function()
      return true
    end)
    stub(FS, "copy_dir", function() end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function()
          hidden = hidden + 1
        end,
      }
    end)
    stub(Shell, "run", function(cmd, opts, on_exit)
      if vim.tbl_contains(cmd, "install") then
        vim.schedule(on_exit)
      else
        vim.schedule(function()
          opts.on_error { code = 1, stdout = "", stderr = "tsc failed" }
        end)
      end
      return {
        wait = function()
          return {}
        end,
      }
    end)

    local status = JS.install_dependencies()
    vim.wait(1000, function()
      return vim.g.kulala_js_installing == false
    end, 5)

    assert.is_false(status)
    assert.is_false(vim.g.kulala_js_installing)
    assert.equal(1, hidden)
    assert.equal("idle", Cmd.queue.status)
    assert.same({}, Cmd.queue.tasks)
  end)

  it("releases the engine when a step cannot start", function()
    DB.session.js_build_ver_repo = "2.0.0"
    DB.settings.js_build_ver_local = "1.0.0"
    stub(FS, "delete_dir", function()
      return true
    end)
    stub(FS, "copy_dir", function() end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function() end,
      }
    end)
    stub(Shell, "run", function()
      return nil
    end)

    assert.is_false(JS.install_dependencies())
    vim.wait(1000, function()
      return vim.g.kulala_js_installing == false
    end, 5)

    assert.is_false(vim.g.kulala_js_installing)
    assert.equal("idle", Cmd.queue.status)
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
