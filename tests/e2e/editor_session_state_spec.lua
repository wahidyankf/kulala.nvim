-- End-to-end examples for specs/behaviours/editor-session-state.feature. The script globals are real: a request's
-- JavaScript script sets them in a real node process, and the clearing commands rewrite the real globals file.
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local helper = require("e2e.helper")
local kulala = require("kulala")

local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

-- Runs one request whose pre-request script sets the globals token, user and count, and waits until the globals file holds
-- all three. It returns the path of that file.
local function set_script_globals(server, folder)
  helper.open_http_file {}
  vim.cmd("only")
  local before = #DB.global_data.responses
  local path = folder .. "/request.http"
  vim.fn.writefile({
    "< {%",
    '  client.global.set("token", "t-1");',
    '  client.global.set("user", "ada");',
    '  client.global.set("count", "3");',
    "%}",
    "GET " .. server.url("/globals"),
  }, path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  kulala.run()
  helper.wait_for_response(before)
  return require("kulala.utils.fs").get_global_scripts_variables_file_path()
end

-- The globals file of an empty set holds one placeholder key, "_", so the placeholder is not a global.
local function saved_globals(path)
  local globals = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
  globals["_"] = nil
  return globals
end

describe("end-to-end: script globals, cached files and response history", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    if server then server.stop() end
    helper.finish(nil, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing globals removes the named globals or all of them
  it("clears the token global and keeps user and count", function()
    server = helper.start_server { ["GET /globals"] = { status = 200, body = "{}" } }
    scratch = vim.fn.tempname()
    vim.fn.mkdir(scratch, "p")
    local path = set_script_globals(server, scratch)
    assert.are.same({ token = "t-1", user = "ada", count = "3" }, saved_globals(path))

    kulala.scripts_clear_global("token")

    assert.are.same({ user = "ada", count = "3" }, saved_globals(path))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing globals removes the named globals or all of them
  it("clears the token and user globals and keeps count", function()
    server = helper.start_server { ["GET /globals"] = { status = 200, body = "{}" } }
    scratch = vim.fn.tempname()
    vim.fn.mkdir(scratch, "p")
    local path = set_script_globals(server, scratch)

    kulala.scripts_clear_global { "token", "user" }

    assert.are.same({ count = "3" }, saved_globals(path))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing globals removes the named globals or all of them
  it("clears every global when all is chosen", function()
    server = helper.start_server { ["GET /globals"] = { status = 200, body = "{}" } }
    scratch = vim.fn.tempname()
    vim.fn.mkdir(scratch, "p")
    local path = set_script_globals(server, scratch)

    kulala.scripts_clear_global()

    assert.are.same({}, saved_globals(path))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing the response history leaves no stored responses
  it("empties the response history when X is pressed in the result window", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "one" },
      ["GET /two"] = { status = 200, body = "two" },
      ["GET /three"] = { status = 200, body = "three" },
    }
    scratch = helper.open_http_file {
      "### one",
      "GET " .. server.url("/one"),
      "",
      "### two",
      "GET " .. server.url("/two"),
      "",
      "### three",
      "GET " .. server.url("/three"),
    }
    local before = #DB.global_data.responses
    kulala.run_all()
    helper.wait_for("three stored responses", function()
      return #DB.global_data.responses - before >= 3 and require("kulala.cmd").queue.status ~= "running"
    end)
    assert.are.equal(3, #DB.global_data.responses - before)

    vim.api.nvim_set_current_win(vim.fn.bufwinid(vim.fn.bufnr(GLOBALS.UI_ID)))
    press("X")

    assert.are.same({}, DB.global_data.responses)
  end)
end)
