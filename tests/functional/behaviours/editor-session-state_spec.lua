---@diagnostic disable: undefined-field, redefined-local
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local kulala = require("kulala")

local h = require("test_helper")

-- Real files in the plugin's cache folders: the script globals file, and the saved response, request data and script
-- output files that a run leaves behind.
describe("clearing script globals and cached files, integration", function()
  local output

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
  end)

  after_each(function()
    output.reset()
    vim.fn.delete(FS.get_global_scripts_variables_file_path())
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing globals removes the named globals or all of them
  it("removes the token global and keeps user and count when token is cleared", function()
    local path = FS.get_global_scripts_variables_file_path()
    FS.write_json(path, { token = "abc", user = "ada", count = 3 })

    kulala.scripts_clear_global("token")

    assert.are.same({ user = "ada", count = 3 }, FS.read_json(path))
    assert.is_truthy(table.concat(output.log, "\n"):find("Cleared global variables: token", 1, true))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing globals removes the named globals or all of them
  it("removes the token and user globals and keeps count when token and user are cleared", function()
    local path = FS.get_global_scripts_variables_file_path()
    FS.write_json(path, { token = "abc", user = "ada", count = 3 })

    kulala.scripts_clear_global { "token", "user" }

    assert.are.same({ count = 3 }, FS.read_json(path))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing globals removes the named globals or all of them
  it("removes every script global when all are cleared", function()
    local path = FS.get_global_scripts_variables_file_path()
    FS.write_json(path, { token = "abc", user = "ada", count = 3 })

    kulala.scripts_clear_global()

    -- An empty globals file holds only the placeholder key that write_json adds, so no global remains.
    assert.are.same({ _ = "" }, FS.read_json(path))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing cached files deletes saved responses, request data and scripts
  it("deletes the saved response, the request data and the script output files", function()
    local saved = {
      GLOBALS.BODY_FILE,
      GLOBALS.HEADERS_FILE,
      GLOBALS.REQUEST_FILE,
      GLOBALS.SCRIPT_PRE_OUTPUT_FILE,
      GLOBALS.SCRIPT_POST_OUTPUT_FILE,
    }
    for _, path in ipairs(saved) do
      vim.fn.writefile({ "saved" }, path)
    end

    kulala.clear_cached_files()

    for _, path in ipairs(saved) do
      assert.equal(0, vim.fn.filereadable(path), path .. " should be deleted")
    end
  end)
end)
