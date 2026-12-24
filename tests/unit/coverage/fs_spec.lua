-- Unit coverage of kulala.utils.fs: the file, directory, OS and editor-function wrappers.
-- Every boundary is a double for one test (tests/unit/README.md). The paths are names only: no file, directory,
-- process or clock is touched.
local Config = require("kulala.config")
local DB = require("kulala.db")
local Formatter = require("kulala.formatter")
local Logger = require("kulala.logger")

-- A private instance of the module, loaded apart from the shared one. The behaviour doubles replace functions of the
-- shared instance, and this spec must run the production functions themselves.
local shared = package.loaded["kulala.utils.fs"]
package.loaded["kulala.utils.fs"] = nil
local Fs = require("kulala.utils.fs")
package.loaded["kulala.utils.fs"] = shared

describe("kulala.utils.fs wrappers", function()
  local snapshot, saved_os, saved_ps, saved_options, saved_buffer
  local buffers = {}

  before_each(function()
    snapshot = assert:snapshot()
    saved_os, saved_ps = Fs.os, Fs.ps
    saved_options, saved_buffer = Config.options, DB.current_buffer
    Config.options = vim.deepcopy(Config.defaults)
    Fs.os, Fs.ps = "unix", "/"
  end)

  after_each(function()
    snapshot:revert()
    Fs.os, Fs.ps = saved_os, saved_ps
    Config.options, DB.current_buffer = saved_options, saved_buffer
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    buffers = {}
  end)

  -- A handle double: records each write, and whether it was closed.
  local function handle()
    local h = { written = {}, closed = false }
    function h.write(self, text)
      table.insert(self.written, text)
      return self
    end
    function h.close()
      h.closed = true
      return true
    end
    return h
  end

  -- Replaces the file handle seam; records each (filename, mode) asked for and hands back the given handle.
  local function open_seam(result)
    local opened = {}
    stub(Fs, "open_handle", function(filename, mode)
      table.insert(opened, { filename = filename, mode = mode })
      return result
    end)
    return opened
  end

  -- Captures what the logger reports (info, warn and error) during the test, in order.
  local function printed()
    local messages = {}
    for _, level in ipairs { "info", "warn", "error" } do
      stub(Logger, level, function(message)
        table.insert(messages, message)
      end)
    end
    return messages
  end

  -- A directory listing double. entries are { name, type } pairs; unlink_error makes every unlink fail.
  local function listing(entries, unlink_error)
    local state = { unlinked = {}, opened = {} }
    stub(vim.uv, "fs_scandir", function(dir)
      table.insert(state.opened, dir)
      if not entries then return nil end
      return { entries = entries, at = 0 }
    end)
    stub(vim.uv, "fs_scandir_next", function(scan)
      scan.at = scan.at + 1
      local entry = scan.entries[scan.at]
      if entry then return entry[1], entry[2] end
      return nil
    end)
    stub(vim.uv, "fs_unlink", function(path)
      if unlink_error then return nil, unlink_error end
      table.insert(state.unlinked, path)
      return true
    end)
    return state
  end

  describe("get_os", function()
    -- vim.fn.has answers 1 for each feature named in `on`, and 0 for every other feature.
    local function has_features(on)
      stub(vim.fn, "has", function(feature)
        return on[feature] and 1 or 0
      end)
    end

    it("answers unix when the editor reports a unix host", function()
      has_features { unix = true }
      assert.are.equal("unix", Fs.get_os())
    end)

    it("answers mac when the host is macOS and not unix", function()
      has_features { mac = true }
      assert.are.equal("mac", Fs.get_os())
    end)

    it("answers windows when win32 is reported", function()
      has_features { win32 = true }
      assert.are.equal("windows", Fs.get_os())
    end)

    it("answers windows when win64 is reported", function()
      has_features { win64 = true }
      assert.are.equal("windows", Fs.get_os())
    end)

    it("answers unknown when no host feature is reported", function()
      has_features {}
      assert.are.equal("unknown", Fs.get_os())
    end)
  end)

  describe("normalize_path", function()
    it("keeps forward slashes and drops repeated or trailing ones on unix", function()
      Fs.os = "unix"
      assert.are.equal("/a/b", Fs.normalize_path("/a//b/"))
    end)

    it("uses backslashes on windows", function()
      Fs.os = "windows"
      assert.are.equal("C:\\a\\b", Fs.normalize_path("C:/a/b"))
    end)
  end)

  describe("copy_file", function()
    it("copies with the uv call and answers what uv answers", function()
      local calls = {}
      stub(vim.uv, "fs_copyfile", function(source, destination, flags)
        table.insert(calls, { source, destination, flags })
        return true
      end)

      assert.is_true(Fs.copy_file("/unit/a.http", "/unit/b.http"))
      assert.are.same({ { "/unit/a.http", "/unit/b.http", 0 } }, calls)
    end)
  end)

  describe("get_current_buffer_dir", function()
    local function named_buffer(name)
      local buf = vim.api.nvim_create_buf(false, true)
      table.insert(buffers, buf)
      vim.api.nvim_buf_set_name(buf, name)
      DB.set_current_buffer(buf)
      return buf
    end

    it("answers the directory of a readable buffer file", function()
      named_buffer("/unit/proj/api.http")
      stub(vim.fn, "filereadable", 1)

      assert.are.equal("/unit/proj", Fs.get_current_buffer_dir())
    end)

    it("falls back to the working directory when the buffer file is not readable", function()
      named_buffer("/unit/proj/new.http")
      stub(vim.fn, "filereadable", 0)
      stub(vim.uv, "cwd", "/unit/elsewhere")

      assert.are.equal("/unit/elsewhere", Fs.get_current_buffer_dir())
    end)
  end)

  describe("write_file", function()
    it("writes the content, closes the handle and answers true", function()
      local h = handle()
      local opened = open_seam(h)

      assert.is_true(Fs.write_file("/unit/out.txt", "hello"))
      assert.are.same({ { filename = "/unit/out.txt", mode = "w" } }, opened)
      assert.are.same({ "hello" }, h.written)
      assert.is_true(h.closed)
    end)

    it("opens for appending when asked to append", function()
      local opened = open_seam(handle())

      Fs.write_file("/unit/out.txt", "more", true)
      assert.are.same({ { filename = "/unit/out.txt", mode = "a" } }, opened)
    end)

    it("opens in binary mode, appending too when asked", function()
      local opened = open_seam(handle())

      Fs.write_file("/unit/out.bin", "x", false, true)
      Fs.write_file("/unit/out.bin", "y", true, true)
      assert.are.same({
        { filename = "/unit/out.bin", mode = "wb" },
        { filename = "/unit/out.bin", mode = "ab" },
      }, opened)
    end)

    it("answers false when the file cannot be opened", function()
      open_seam(nil)

      assert.is_false(Fs.write_file("/unit/locked/out.txt", "hello"))
    end)
  end)

  describe("delete_file", function()
    it("answers true when vim deletes the file", function()
      local deleted = {}
      stub(vim.fn, "delete", function(name)
        table.insert(deleted, name)
        return 0
      end)

      assert.is_true(Fs.delete_file("/unit/old.txt"))
      assert.are.same({ "/unit/old.txt" }, deleted)
    end)

    it("answers false when vim cannot delete the file", function()
      stub(vim.fn, "delete", -1)

      assert.is_false(Fs.delete_file("/unit/locked.txt"))
    end)
  end)

  describe("ensure_dir_exists", function()
    it("creates a missing directory with its parents", function()
      local made = {}
      stub(vim.fn, "isdirectory", 0)
      stub(vim.fn, "mkdir", function(dir, mode)
        table.insert(made, { dir, mode })
        return 1
      end)

      Fs.ensure_dir_exists("/unit/cache/kulala")
      assert.are.same({ { "/unit/cache/kulala", "p" } }, made)
    end)
  end)

  describe("copy_dir", function()
    -- vim.system records each command; its wait() answers at once.
    local function commands()
      local ran = {}
      stub(vim, "system", function(cmd)
        table.insert(ran, cmd)
        return {
          wait = function()
            return { code = 0 }
          end,
        }
      end)
      return ran
    end

    it("copies the contents of a unix directory with cp", function()
      local ran = commands()

      Fs.copy_dir("/unit/src", "/unit/dst")
      assert.are.same({ { "cp", "-r", "/unit/src/.", "/unit/dst" } }, ran)
    end)

    it("copies the contents of a windows directory with xcopy", function()
      local ran = commands()
      Fs.os, Fs.ps = "windows", "\\"

      Fs.copy_dir("C:\\src", "D:\\dst")
      assert.are.same({ { "xcopy", "/H", "/E", "/I", "C:\\src\\*", "D:\\dst" } }, ran)
    end)
  end)

  describe("directory listing deletes", function()
    it("deletes the request script files and keeps hidden entries and sub-directories", function()
      local state = listing {
        { "a.js", "file" },
        { "request_variables.json", "file" },
        { ".keep", "file" },
        { "sub", "directory" },
      }
      stub(vim.fn, "stdpath", "/unit/cache")
      stub(vim.fn, "isdirectory", 1)

      Fs.delete_request_scripts_files()
      assert.are.same({ "/unit/cache/kulala/scripts/requests" }, state.opened)
      assert.are.same({
        "/unit/cache/kulala/scripts/requests/a.js",
        "/unit/cache/kulala/scripts/requests/request_variables.json",
      }, state.unlinked)
    end)

    it("deletes the cached files except cookies and reports what it removed", function()
      local state = listing { { "request.json", "file" }, { "cookies.txt", "file" }, { "log.txt", "file" } }
      local messages = printed()
      stub(vim.fn, "stdpath", "/unit/cache")
      stub(vim.fn, "isdirectory", 1)

      Fs.delete_cached_files()
      assert.are.same({ "/unit/cache/kulala/request.json", "/unit/cache/kulala/log.txt" }, state.unlinked)
      assert.are.same({ "Deleted files:\n- /unit/cache/kulala/request.json\n- /unit/cache/kulala/log.txt\n" }, messages)
    end)

    it("reports nothing when the cached files are deleted silently", function()
      listing { { "request.json", "file" } }
      local messages = printed()
      stub(vim.fn, "stdpath", "/unit/cache")
      stub(vim.fn, "isdirectory", 1)

      Fs.delete_cached_files(true)
      assert.are.same({}, messages)
    end)

    it("logs an error and answers nothing when the directory cannot be opened", function()
      listing(nil)
      local messages = printed()

      assert.are.same({}, Fs.delete_files_in_directory("/unit/missing"))
      assert.are.same({ "Error opening directory: /unit/missing" }, messages)
    end)

    it("logs each file that cannot be deleted and leaves it out of the answer", function()
      listing({ { "locked.json", "file" } }, "EACCES: permission denied")
      local messages = printed()

      assert.are.same({}, Fs.delete_files_in_directory("/unit/cache/kulala"))
      assert.are.same({ "Error deleting file: /unit/cache/kulala/locked.json: EACCES: permission denied" }, messages)
    end)
  end)

  describe("executables", function()
    it("answers true when vim finds the command", function()
      local asked = {}
      stub(vim.fn, "executable", function(cmd)
        table.insert(asked, cmd)
        return 1
      end)

      assert.is_true(Fs.command_exists("curl"))
      assert.are.same({ "curl" }, asked)
    end)

    it("answers false when vim does not find the command", function()
      stub(vim.fn, "executable", 0)

      assert.is_false(Fs.command_exists("nope"))
    end)

    it("does not mark a file executable on windows and answers false", function()
      Fs.os = "windows"

      assert.is_false(Fs.make_executable("/unit/run.sh"))
    end)

    it("answers the path that vim finds for the command", function()
      stub(vim.fn, "exepath", function(cmd)
        return "/usr/bin/" .. cmd
      end)

      assert.are.equal("/usr/bin/curl", Fs.command_path("curl"))
    end)
  end)

  describe("temporary files", function()
    before_each(function()
      stub(vim.fn, "tempname", "/unit/tmp/tmp-1")
    end)

    it("writes the content to a new temporary file and answers its path", function()
      local h = handle()
      local opened = open_seam(h)

      assert.are.equal("/unit/tmp/tmp-1", Fs.get_temp_file("body"))
      assert.are.same({ { filename = "/unit/tmp/tmp-1", mode = "w" } }, opened)
      assert.are.same({ "body" }, h.written)
    end)

    it("opens the binary temporary file in binary mode", function()
      local opened = open_seam(handle())

      Fs.get_binary_temp_file("\0x")
      assert.are.same({ { filename = "/unit/tmp/tmp-1", mode = "wb" } }, opened)
    end)

    it("answers nil when the temporary file cannot be opened", function()
      open_seam(nil)

      assert.is_nil(Fs.get_temp_file("body"))
    end)
  end)

  describe("read_file_lines", function()
    it("answers the lines of the file in order", function()
      local parts = { "one", "two" }
      local source = {
        lines = function()
          local i = 0
          return function()
            i = i + 1
            return parts[i]
          end
        end,
        close = function()
          return true
        end,
      }
      local opened = open_seam(source)

      assert.are.same({ "one", "two" }, Fs.read_file_lines("/unit/list.txt"))
      assert.are.same({ { filename = "/unit/list.txt", mode = "r" } }, opened)
    end)

    it("answers an empty list when the file cannot be opened", function()
      open_seam(nil)

      assert.are.same({}, Fs.read_file_lines("/unit/missing.txt"))
    end)
  end)

  describe("include_file", function()
    it("copies the chunks of the included file into the target handle", function()
      local chunks = { "abc", "def" }
      local source = {
        read = function()
          return table.remove(chunks, 1)
        end,
        close = function()
          return true
        end,
      }
      local target = handle()
      local opened = open_seam(source)

      assert.is_true(Fs.include_file(target, "/unit/part.txt"))
      assert.are.same({ "abc", "def" }, target.written)
      assert.are.same({ { filename = "/unit/part.txt", mode = "rb" } }, opened)
    end)

    it("answers nil and writes nothing when the included file cannot be opened", function()
      local target = handle()
      open_seam(nil)

      assert.is_nil(Fs.include_file(target, "/unit/missing.txt"))
      assert.are.same({}, target.written)
    end)
  end)

  describe("write_json", function()
    it("writes the encoded table", function()
      local h = handle()
      open_seam(h)

      Fs.write_json("/unit/data.json", { a = 1 })
      assert.are.same({ '{"a":1}' }, h.written)
    end)

    it("formats the JSON with the formatter when format options are given", function()
      local h = handle()
      open_seam(h)
      local formatted = {}
      stub(Formatter, "json", function(content, opts)
        table.insert(formatted, { content, opts })
        return "formatted"
      end)

      Fs.write_json("/unit/data.json", { a = 1 }, true)
      assert.are.same({ { '{"a":1}', { escape = false } } }, formatted)
      assert.are.same({ "formatted" }, h.written)
    end)
  end)

  describe("find_all_http_files", function()
    it("lists the request files of the folder itself, not those of the folders below it", function()
      stub(vim.fn, "isdirectory", 1)
      local listings = {
        ["/unit/p"] = { { "a.http", "file" }, { "sub", "directory" }, { "notes.txt", "file" } },
        ["/unit/p/sub"] = { { "b.http", "file" } },
      }
      stub(vim.uv, "fs_scandir", function(dir)
        if not listings[dir] then return nil end
        return { entries = listings[dir], at = 0 }
      end)
      stub(vim.uv, "fs_scandir_next", function(scan)
        scan.at = scan.at + 1
        local entry = scan.entries[scan.at]
        if entry then return entry[1], entry[2] end
        return nil
      end)

      assert.same({ "/unit/p/a.http" }, Fs.find_all_http_files("/unit/p"))
    end)
  end)

  describe("delete_dir", function()
    it("deletes the directory and everything in it, and reports that it did", function()
      local deleted = {}
      stub(vim.fn, "isdirectory", 1)
      stub(vim.fn, "delete", function(path, flags)
        table.insert(deleted, { path, flags })
        return 0
      end)

      assert.is_true(Fs.delete_dir("/unit/cache/build"))
      assert.same({ { "/unit/cache/build", "rf" } }, deleted)
    end)

    it("does nothing when the directory is absent", function()
      stub(vim.fn, "isdirectory", 0)
      local delete = stub(vim.fn, "delete")

      assert.is_false(Fs.delete_dir("/unit/cache/build"))
      assert.stub(delete).was_not_called()
    end)
  end)
end)
