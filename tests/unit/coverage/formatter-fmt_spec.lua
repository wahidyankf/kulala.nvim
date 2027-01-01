-- Plain unit spec for kulala.formatter.fmt (coverage batch c): the one-off formatter, its install-and-build flow,
-- the overlay that the build copies, and the convert error report. The process runner, the file helpers, the
-- progress window and the settings write are doubled.
local D = require("unit.behaviours.doubles")
local Db = require("kulala.db")
local Float = require("kulala.ui.float")
local Fmt = require("kulala.formatter.fmt")
local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")
local Shell = require("kulala.cmd.shell_utils")

-- Calls a process exit callback from a libuv callback, the context that process exits run in. Neovim rejects the editor
-- API and vim.system():wait() there, so a double that runs the callback on the main loop would hide that failure.
local function exit_from_process(on_exit)
  local timer = assert(vim.uv.new_timer())
  timer:start(0, 0, function()
    timer:close()
    on_exit()
  end)
end

local FMT_DIR = Fs.get_plugin_root_dir() .. "/../../fmt"
local OVERLAY_DIR = Fs.join_paths(Fs.get_plugin_root_dir(), "formatter", "fmt-overlay")
local FMT_BUILD_DIR = Fs.join_paths(Fs.get_plugin_tmp_dir(), "fmt")
local FMT_CLI = Fs.join_paths(FMT_BUILD_DIR, "dist", "cli.cjs")

-- The submodule package at version 2.0.0, and an overlay whose one file matches its manifest.
-- The Node module ABI that the build identity reads. A test changes it to show that the identity follows it.
local node_abi = "131"

local function sources_in_place()
  D.files[FMT_DIR .. "/package.json"] = vim.json.encode { version = "2.0.0" }
  D.files[OVERLAY_DIR .. "/package.json"] = "overlay package"
  D.files[OVERLAY_DIR .. "/manifest.json"] =
    vim.json.encode { files = { ["package.json"] = vim.fn.sha256("overlay package") } }
  stub(Fmt, "node_abi", function()
    return node_abi
  end)
end

describe("kulala.formatter.fmt one-off formatting", function()
  local runs, saved_local, saved_repo, snapshot

  before_each(function()
    snapshot = assert:snapshot()
    runs = {}
    saved_local, saved_repo = Db.settings.fmt_build_ver_local, Db.session.fmt_build_ver_repo
    D.install()
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
    Db.settings.fmt_build_ver_local = saved_local
    Db.session.fmt_build_ver_repo = saved_repo
    vim.g.kulala_fmt_installing = nil
  end)

  it("sends the lines as one text to the formatter and returns its output", function()
    stub(Shell, "run", function(cmd, opts)
      table.insert(runs, { cmd = cmd, opts = opts })
      return {
        wait = function()
          return { code = 0, stdout = "GET /x\n" }
        end,
      }
    end)

    assert.equal("GET /x\n", Fmt.format { "GET   /x", "Accept: a" })
    assert.equal("GET   /x\nAccept: a\n", runs[1].opts.stdin)

    local n = #runs[1].cmd
    assert.same({ "format", "--stdin" }, { runs[1].cmd[n - 1], runs[1].cmd[n] })
  end)

  it("returns the input text when the formatter fails", function()
    stub(Shell, "run", function()
      return {
        wait = function()
          return { code = 1, stdout = "", stderr = "bad" }
        end,
      }
    end)

    assert.equal("GET /x\n", Fmt.format("GET /x"))
  end)

  it("returns the input text when the formatter does not start", function()
    stub(Shell, "run", function()
      return nil
    end)

    assert.equal("GET /x\n", Fmt.format("GET /x"))
  end)

  it("skips the install when the installed formatter matches this build", function()
    sources_in_place()
    D.files[FMT_CLI] = "built"
    Db.settings.fmt_build_ver_local = Fmt.build_identity()
    local installs = 0
    stub(Shell, "run", function()
      installs = installs + 1
      return {}
    end)

    assert.is_true(Fmt.check_formatter())
    assert.equal(0, installs)
  end)

  it("copies, installs and builds the formatter, then calls back once the build has finished", function()
    sources_in_place()
    Db.settings.fmt_build_ver_local = "1.0.0"
    local identity = Fmt.build_identity()
    local copies, hidden, callbacks = 0, 0, 0

    stub(Logger, "warn", function() end)
    stub(vim, "system", function()
      return {
        wait = function()
          return { code = 1, stdout = "" }
        end,
      }
    end)
    stub(Fs, "copy_dir", function()
      copies = copies + 1
    end)
    stub(Fs, "write_json", function()
      return true
    end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function()
          hidden = hidden + 1
        end,
      }
    end)
    stub(Shell, "run", function(cmd, _, on_exit)
      table.insert(runs, cmd)
      vim.schedule(on_exit)
      return {
        wait = function()
          return {}
        end,
      }
    end)

    local result = Fmt.check_formatter(function()
      callbacks = callbacks + 1
    end)

    vim.wait(1000, function()
      return vim.g.kulala_fmt_installing == false
    end, 5)

    assert.is_false(result)
    assert.equal(1, copies)
    assert.equal(3, #runs)
    assert.is_true(vim.tbl_contains(runs[1], "install"))
    assert.is_true(vim.tbl_contains(runs[2], "node-gyp"))
    assert.is_true(vim.tbl_contains(runs[3], "build"))
    assert.equal(identity, Db.settings.fmt_build_ver_local)
    assert.equal(1, callbacks)
    assert.equal(1, hidden)
  end)

  it("waits for the native build before the wait path returns, so the CLI exists when it returns", function()
    sources_in_place()
    Db.settings.fmt_build_ver_local = "1.0.0"
    local waited = {}

    stub(Logger, "warn", function() end)
    stub(vim, "system", function()
      return {
        wait = function()
          return { code = 1, stdout = "" }
        end,
      }
    end)
    stub(Fs, "copy_dir", function() end)
    stub(Fs, "write_json", function()
      return true
    end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function() end,
      }
    end)
    stub(Shell, "run", function(cmd, _, on_exit)
      local index = #runs + 1
      table.insert(runs, cmd)
      local handle = {}
      handle.wait = function()
        table.insert(waited, index)
        -- A process's exit callback has run by the time its wait returns, as vim.system guarantees.
        if on_exit then on_exit { code = 0, stdout = "", stderr = "" } end
        return { code = 0, stdout = "", stderr = "" }
      end
      return handle
    end)

    Fmt.check_formatter(nil, true)
    vim.wait(1000, function()
      return vim.g.kulala_fmt_installing == false
    end, 5)

    assert.equal(3, #runs)
    assert.is_true(vim.tbl_contains(runs[2], "node-gyp"))
    assert.same({ 1, 2, 3 }, waited)
  end)

  it("frees the formatter when a build step cannot start", function()
    sources_in_place()
    Db.settings.fmt_build_ver_local = "1.0.0"
    local hidden = 0

    stub(Logger, "warn", function() end)
    stub(vim, "system", function()
      return {
        wait = function()
          return { code = 1, stdout = "" }
        end,
      }
    end)
    stub(Fs, "copy_dir", function() end)
    stub(Fs, "write_json", function()
      return true
    end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function()
          hidden = hidden + 1
        end,
      }
    end)
    local calls = 0
    stub(Shell, "run", function(_, _, on_exit)
      calls = calls + 1
      if calls == 2 then return nil end -- the native build cannot start
      vim.schedule(on_exit)
      return {
        wait = function()
          return {}
        end,
      }
    end)

    Fmt.check_formatter()
    vim.wait(1000, function()
      return vim.g.kulala_fmt_installing == false
    end, 5)

    assert.is_false(vim.g.kulala_fmt_installing)
    assert.equal(2, calls)
    assert.equal(1, hidden)
  end)

  it("frees the formatter from a failing process callback, which runs outside the main loop", function()
    sources_in_place()
    Db.settings.fmt_build_ver_local = "1.0.0"
    local hidden = 0

    stub(Logger, "warn", function() end)
    stub(vim, "system", function()
      return {
        wait = function()
          return { code = 1, stdout = "" }
        end,
      }
    end)
    stub(Fs, "copy_dir", function() end)
    stub(Fs, "write_json", function()
      return true
    end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function()
          -- The window close is an editor call, which a process callback is not allowed to make.
          vim.api.nvim_get_option_value("tabstop", {})
          hidden = hidden + 1
        end,
      }
    end)
    stub(Shell, "run", function(_, opts)
      exit_from_process(function()
        opts.on_error { code = 1, stdout = "", stderr = "install failed" }
      end)
      return {
        wait = function()
          return {}
        end,
      }
    end)

    Fmt.check_formatter()
    vim.wait(1000, function()
      return vim.g.kulala_fmt_installing == false
    end, 5)

    assert.is_false(vim.g.kulala_fmt_installing)
    assert.equal(1, hidden)
  end)

  it("reads the module ABI that Node prints, and has no ABI when Node prints none", function()
    stub(vim, "system", function()
      return {
        wait = function()
          return { code = 0, stdout = "131\n" }
        end,
      }
    end)
    assert.equal("131", Fmt.node_abi())

    vim.system.invocations = nil
    stub(vim, "system", function()
      return {
        wait = function()
          return { code = 1, stdout = "" }
        end,
      }
    end)
    assert.is_nil(Fmt.node_abi())
  end)

  it("gives each Node module ABI its own build identity", function()
    sources_in_place()

    node_abi = "131"
    local current = Fmt.build_identity()
    node_abi = "127"
    local other = Fmt.build_identity()
    node_abi = "131"

    assert.is_string(current)
    assert.is_not_equal(current, other)
  end)

  it("clears the formatter build copy before the submodule is copied over it", function()
    sources_in_place()
    Db.settings.fmt_build_ver_local = "1.0.0"
    local stale = FMT_BUILD_DIR .. "/src/stale.ts"
    D.files[stale] = "left by an older build"
    local seen = {}

    stub(Logger, "warn", function() end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function() end,
      }
    end)
    stub(Fs, "write_json", function()
      return true
    end)
    stub(Fs, "copy_dir", function()
      table.insert(seen, D.files[stale] == nil and "copied over a clean build" or "copied over a stale file")
    end)
    stub(Shell, "run", function(_, _, on_exit)
      vim.schedule(on_exit)
      return {
        wait = function()
          return {}
        end,
      }
    end)

    Fmt.check_formatter()
    vim.wait(1000, function()
      return vim.g.kulala_fmt_installing == false
    end, 5)

    assert.same({ "copied over a clean build" }, seen)
  end)

  it("builds the native grammar against the headers that the running Node ships", function()
    sources_in_place()
    Db.settings.fmt_build_ver_local = "1.0.0"
    D.files["/unit/node/include/node/common.gypi"] = "gypi"
    local probed_in_fast_event = {}
    stub(vim, "system", function()
      table.insert(probed_in_fast_event, vim.in_fast_event())
      return {
        wait = function()
          return { code = 0, stdout = "/unit/node/bin/node\n" }
        end,
      }
    end)
    stub(Fs, "copy_dir", function() end)
    stub(Fs, "write_json", function()
      return true
    end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function() end,
      }
    end)
    -- every step's exit runs in the process callback context, as it does in the editor
    stub(Shell, "run", function(cmd, _, on_exit)
      table.insert(runs, cmd)
      exit_from_process(on_exit)
      return {
        wait = function()
          return {}
        end,
      }
    end)

    Fmt.check_formatter()
    vim.wait(1000, function()
      return vim.g.kulala_fmt_installing == false
    end, 5)

    -- the headers are probed before the build starts, never in the process callback, where Neovim refuses the call
    assert.same({ false }, probed_in_fast_event)
    assert.same({ "--nodedir", "/unit/node" }, { runs[2][#runs[2] - 1], runs[2][#runs[2]] })
  end)

  it("lets node-gyp find the headers when Node does not report its executable", function()
    sources_in_place()
    stub(vim, "system", function()
      return {
        wait = function()
          return { code = 0, stdout = "" }
        end,
      }
    end)

    assert.is_nil(Fmt.node_headers_dir())
  end)

  it("lets node-gyp find the headers when the running Node ships none", function()
    sources_in_place()
    Db.settings.fmt_build_ver_local = "1.0.0"
    stub(vim, "system", function()
      return {
        wait = function()
          return { code = 0, stdout = "/unit/shim/node\n" }
        end,
      }
    end)
    stub(Fs, "copy_dir", function() end)
    stub(Fs, "write_json", function()
      return true
    end)
    stub(Float, "create_progress_float", function()
      return {
        hide = function() end,
      }
    end)
    stub(Shell, "run", function(cmd, _, on_exit)
      table.insert(runs, cmd)
      vim.schedule(on_exit)
      return {
        wait = function()
          return {}
        end,
      }
    end)

    Fmt.check_formatter()
    vim.wait(1000, function()
      return vim.g.kulala_fmt_installing == false
    end, 5)

    assert.is_true(vim.tbl_contains(runs[2], "node-gyp"))
    assert.is_false(vim.tbl_contains(runs[2], "--nodedir"))
  end)

  it("converts a .bru file as a Bruno request, from the folder that holds it", function()
    sources_in_place()
    D.files[FMT_CLI] = "built"
    Db.settings.fmt_build_ver_local = Fmt.build_identity()
    stub(vim.fn, "isdirectory", 0)
    stub(Shell, "run", function(cmd, opts)
      table.insert(runs, { cmd = cmd, opts = opts })
      return {
        wait = function()
          return nil
        end,
      }
    end)

    Fmt.convert(nil, "/unit/bruno/login.bru")

    local cmd = runs[1].cmd
    local n = #cmd
    assert.same({ "--from", "bruno", "/unit/bruno" }, { cmd[n - 2], cmd[n - 1], cmd[n] })
  end)

  it("keeps a Bruno collection folder as the path it converts", function()
    sources_in_place()
    D.files[FMT_CLI] = "built"
    Db.settings.fmt_build_ver_local = Fmt.build_identity()
    stub(vim.fn, "isdirectory", 1)
    stub(Shell, "run", function(cmd, opts)
      table.insert(runs, { cmd = cmd, opts = opts })
      return {
        wait = function()
          return nil
        end,
      }
    end)

    Fmt.convert(nil, "/unit/Sample.bru")

    assert.equal("/unit/Sample.bru", runs[1].cmd[#runs[1].cmd])
  end)

  it("logs an error and stops when the formatter version cannot be read", function()
    Db.session.fmt_build_ver_repo = nil
    stub(Fs, "read_json", function()
      error("unreadable package")
    end)
    local errors = {}
    stub(Logger, "error", function(message)
      table.insert(errors, message)
    end)

    assert.is_nil(Fmt.convert("postman", "/unit/collection.json"))
    assert.equal(1, #errors)
    assert.truthy(errors[1]:find("Errors updating formatter", 1, true))
    assert.truthy(errors[1]:find("unreadable package", 1, true))
  end)

  it("reports an overlay manifest that lists no files", function()
    D.files[OVERLAY_DIR .. "/manifest.json"] = vim.json.encode { files = {} }

    local files, reason = Fmt.read_overlay()

    assert.is_nil(files)
    assert.equal("the overlay manifest lists no files", reason)
  end)

  it("refuses an overlay file that differs from its manifest before a build starts", function()
    sources_in_place()
    D.files[OVERLAY_DIR .. "/package.json"] = "edited overlay package"

    local files, reason = Fmt.read_overlay()

    assert.is_nil(files)
    assert.equal("overlay file does not match its manifest: package.json", reason)
    assert.is_nil(Fmt.build_identity())
  end)

  it("has no build identity while the submodule package is missing", function()
    sources_in_place()
    D.files[FMT_DIR .. "/package.json"] = nil

    local identity, reason = Fmt.build_identity()

    assert.is_nil(identity)
    assert.equal("the fmt submodule or its overlay manifest is missing", reason)
  end)

  it("stops the formatter with a message when node or pnpm is not on the PATH", function()
    local errors = {}
    stub(Logger, "error", function(message)
      table.insert(errors, message)
    end)
    stub(vim.fn, "exepath", function()
      return ""
    end)
    stub(vim.fn, "stdpath", function()
      return "/unit/cache"
    end)

    -- the module reads node and pnpm when it loads, so it is loaded again with neither on the PATH
    package.loaded["kulala.formatter.fmt"] = nil
    local Unfound = require("kulala.formatter.fmt")
    package.loaded["kulala.formatter.fmt"] = Fmt

    assert.is_false(Unfound.check_formatter())
    assert.equal("Formatter is not ready: node and pnpm must be on the PATH", errors[1])
  end)

  it("names the overlay file that cannot be written into the build copy", function()
    sources_in_place()
    stub(Fs, "write_file", function()
      return false
    end)

    local ok, reason = Fmt.stage_overlay()

    assert.is_nil(ok)
    assert.equal("could not write package.json", reason)
  end)
end)
