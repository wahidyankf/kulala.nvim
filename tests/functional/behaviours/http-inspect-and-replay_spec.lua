-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
---@diagnostic disable: undefined-field
local CONFIG = require("kulala.config")
local GLOBALS = require("kulala.globals")
local Inspect = require("kulala.parser.inspect")
local h = require("test_helper")
local parser = require("kulala.parser.request")

-- Real files and real buffers: each .http file is written to a temp folder and opened, so the request file and the
-- messages come from the plugin as a user sees them. No network: nothing is sent.
describe("HTTP inspect and replay (integration)", function()
  local dir, shown, snapshot

  local function open_http(name, lines)
    local path = dir .. "/" .. name
    vim.fn.writefile(lines, path)
    vim.cmd.edit(path)
    return path
  end

  before_each(function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    shown = {}
    snapshot = assert:snapshot()
    stub(vim, "print", function(message)
      table.insert(shown, message)
    end)
    CONFIG.setup { debug = true }
  end)

  after_each(function()
    snapshot:revert()
    h.delete_all_bufs()
    vim.fn.delete(dir, "rf")
    CONFIG.setup {}
  end)

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Inspect in a buffer with no request logs that none were found
  it("logs that no request was found when the buffer holds only a comment", function()
    open_http("none.http", { "# no requests here" })

    local contents = Inspect.get_contents()

    assert.are.same({}, contents)
    assert.is_true(vim.iter(shown):any(function(message)
      return tostring(message):find("No requests found in the document", 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Parsing a .http file with two requests saves one request.json file in the cache folder
  it("saves one request.json that describes the request that was parsed", function()
    vim.fn.delete(GLOBALS.REQUEST_FILE)
    open_http("two.http", { "GET https://api.example.com/one", "", "###", "GET https://api.example.com/two" })

    parser.parse()

    local saved = vim.json.decode(table.concat(vim.fn.readfile(GLOBALS.REQUEST_FILE), "\n"))
    assert.is_same("https://api.example.com/one", saved.url)
  end)
end)
