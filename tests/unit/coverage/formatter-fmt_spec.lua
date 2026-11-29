-- Plain unit spec for kulala.formatter.fmt (coverage batch c): the one-off formatter, its install-and-build flow, and
-- the convert error report. The process runner, the file helpers, the progress window and the settings write are
-- doubled.
local Db = require("kulala.db")
local Float = require("kulala.ui.float")
local Fmt = require("kulala.formatter.fmt")
local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")
local Shell = require("kulala.cmd.shell_utils")

describe("kulala.formatter.fmt one-off formatting", function()
  local runs, saved_local, saved_repo, snapshot

  before_each(function()
    snapshot = assert:snapshot()
    runs = {}
    saved_local, saved_repo = Db.settings.fmt_build_ver_local, Db.session.fmt_build_ver_repo
  end)

  after_each(function()
    snapshot:revert()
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
    Db.session.fmt_build_ver_repo = "2.0.0"
    Db.settings.fmt_build_ver_local = "2.0.0"
    local installs = 0
    stub(Shell, "run", function()
      installs = installs + 1
      return {}
    end)

    assert.is_true(Fmt.check_formatter())
    assert.equal(0, installs)
  end)

  it("copies, installs and builds the formatter, then calls back once the build has finished", function()
    Db.session.fmt_build_ver_repo = "2.0.0"
    Db.settings.fmt_build_ver_local = "1.0.0"
    local copies, hidden, callbacks = 0, 0, 0

    stub(Logger, "warn", function() end)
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
      return {
        wait = function()
          on_exit()
          return {}
        end,
      }
    end)

    local result = Fmt.check_formatter(function()
      callbacks = callbacks + 1
    end, true)

    vim.wait(1000, function()
      return vim.g.kulala_fmt_installing == false
    end, 5)

    assert.is_false(result)
    assert.equal(1, copies)
    assert.equal("install", runs[1][2])
    assert.equal("run", runs[2][2])
    assert.equal("2.0.0", Db.settings.fmt_build_ver_local)
    assert.equal(1, callbacks)
    assert.equal(1, hidden)
  end)

  it("converts a .bru file as a Bruno request, from the folder that holds it", function()
    Db.session.fmt_build_ver_repo = "2.0.0"
    Db.settings.fmt_build_ver_local = "2.0.0"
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
    Db.session.fmt_build_ver_repo = "2.0.0"
    Db.settings.fmt_build_ver_local = "2.0.0"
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
end)
