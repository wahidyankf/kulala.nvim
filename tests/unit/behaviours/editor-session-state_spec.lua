-- Unit binding for editor-session-state.feature.
-- Behaviour unit specs. Hermetic: every boundary is a double for one test (see tests/unit/README.md).
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local Kulala = require("kulala")
local UI = require("kulala.ui")

-- Captured before any double is installed: doubles.lua replaces this function with a no-op.
local real_delete_cached_files = FS.delete_cached_files

-- The doubles of the current test. after_each puts each back, in reverse order.
local reverts = {}

local function swap(owner, key, replacement)
  reverts[#reverts + 1] = stub(owner, key, replacement)
end

-- The script globals file. The doubles keep its JSON in memory.
local GLOBALS_FILE = "/unit/vars/global.json"

local function set_globals()
  D.files[GLOBALS_FILE] = vim.json.encode { token = "abc", user = "ada", count = 3 }
end

-- The global names left. write_json adds a placeholder key to an empty file; it is not a global.
local function globals_left()
  local globals = vim.json.decode(D.files[GLOBALS_FILE])
  globals._ = nil
  return globals
end

local function open_document(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. ".http") -- an .http name, so the whole buffer is the document
  vim.api.nvim_set_current_buf(buf)
  DB.set_current_buffer(buf)
  return buf
end

-- The callback of the normal-mode key lhs in buf, as the key press runs it.
local function key_callback(buf, lhs)
  ---@param m vim.api.keyset.get_keymap
  local map = vim.iter(vim.api.nvim_buf_get_keymap(buf, "n")):find(function(m)
    return m.lhs == lhs
  end)
  assert.is_not_nil(map, "no normal-mode map " .. lhs .. " in the result window")
  return map.callback
end

local function message_shown(text)
  return vim.iter(D.messages):any(function(m)
    return m == text
  end)
end

-- Stands for the directory scan and unlink of the cache folder: removes each plain file that sits directly in dir
-- and is neither hidden nor skipped, and returns the removed paths as the real call does.
local function scan_and_unlink(dir, skip)
  local removed = {}
  for path in pairs(D.files) do
    local parent, name = path:match("^(.*)/([^/]+)$")
    if parent == dir and not name:match("^%.") and not vim.tbl_contains(skip or {}, name) then
      table.insert(removed, path)
    end
  end
  for _, path in ipairs(removed) do
    D.files[path] = nil
  end
  return removed
end

describe("editor session state", function()
  before_each(function()
    D.install()
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
    stub(vim.fn, "strftime", function()
      return "2023-11-14 22:13:20" -- the report summary's time, fixed for the test
    end)
  end)

  after_each(function()
    for i = #reverts, 1, -1 do
      reverts[i]:revert()
    end
    reverts = {}
    D.reset()
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing globals removes the named globals or all of them
  it("removes the token global and keeps user and count when token is cleared", function()
    swap(FS, "get_global_scripts_variables_file_path", function()
      return GLOBALS_FILE
    end)
    set_globals()

    Kulala.scripts_clear_global("token")

    assert.are.same({ user = "ada", count = 3 }, globals_left())
    assert.is_true(message_shown("Cleared global variables: token"))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing globals removes the named globals or all of them
  it("removes the token and user globals and keeps count when token and user are cleared", function()
    swap(FS, "get_global_scripts_variables_file_path", function()
      return GLOBALS_FILE
    end)
    set_globals()

    Kulala.scripts_clear_global { "token", "user" }

    assert.are.same({ count = 3 }, globals_left())
    assert.is_true(message_shown("Cleared global variables: token, user"))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing globals removes the named globals or all of them
  it("removes every script global when all are cleared", function()
    swap(FS, "get_global_scripts_variables_file_path", function()
      return GLOBALS_FILE
    end)
    set_globals()

    Kulala.scripts_clear_global()

    assert.are.same({}, globals_left())
    assert.is_true(message_shown("Cleared global variables: all"))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing cached files deletes saved responses, request data and scripts
  it("deletes the saved response, the request data and the script output files", function()
    local cache_dir = GLOBALS.BODY_FILE:match("^(.*)/[^/]+$")
    swap(FS, "get_plugin_tmp_dir", function()
      return cache_dir
    end)
    swap(FS, "delete_files_in_directory", scan_and_unlink)
    swap(FS, "delete_cached_files", real_delete_cached_files)

    local saved = {
      GLOBALS.BODY_FILE,
      GLOBALS.HEADERS_FILE,
      GLOBALS.REQUEST_FILE,
      GLOBALS.SCRIPT_PRE_OUTPUT_FILE,
      GLOBALS.SCRIPT_POST_OUTPUT_FILE,
    }
    for _, path in ipairs(saved) do
      D.files[path] = "saved"
    end

    Kulala.clear_cached_files()

    for _, path in ipairs(saved) do
      assert.is_nil(D.files[path], path .. " should be deleted")
    end
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing the response history leaves no stored responses
  it("leaves no stored responses after X is pressed in the result window", function()
    open_document { "POST https://request_1", "###", "POST https://request_1", "###", "POST https://request_2" }

    Kulala.run_all()
    vim.wait(3000, function()
      return #DB.global_data.responses == 3
    end, 5)
    assert.are.equal(3, #DB.global_data.responses)

    key_callback(UI.get_kulala_buffer(), "X")()

    assert.are.same({}, DB.global_data.responses)
  end)
end)
