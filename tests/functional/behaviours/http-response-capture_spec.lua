-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local INTERNAL = require("kulala.internal_processing")
local h = require("test_helper")
local parser = require("kulala.parser.request")

-- Real files and a real buffer: each .http file is written to a temp folder and opened, so relative paths, body temp
-- files and the environment file are read from disk as they are for a user. No network: curl is never started.

describe("HTTP response capture into environment variables (integration)", function()
  local dir, restore

  local function open_http(name, lines)
    local path = dir .. "/" .. name
    vim.fn.writefile(lines, path)
    vim.cmd.edit(path)
    return path
  end

  before_each(function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    restore = {}
    DB.data = nil
  end)

  after_each(function()
    for i = #restore, 1, -1 do
      CONFIG.options[restore[i].key] = restore[i].value
    end
    vim.g.kulala_selected_env = nil
    DB.data = nil
    h.delete_all_bufs()
    vim.fn.delete(dir, "rf")
  end)

  local shown, snapshot

  local function shown_has(text)
    return vim.iter(shown):any(function(message)
      return tostring(message):find(text, 1, true) ~= nil
    end)
  end

  before_each(function()
    snapshot = assert:snapshot()
    shown = {}
    stub(vim, "print", function(message)
      table.insert(shown, message)
    end)
  end)

  after_each(function()
    snapshot:revert()
  end)

  after_each(function()
    vim.fn.delete(GLOBALS.BODY_FILE)
    vim.fn.delete(GLOBALS.HEADERS_FILE)
  end)

  local function tag_value(request, name)
    ---@param m { name: string, value: string }
    local found = vim.iter(request.metadata):find(function(m)
      return m.name == name
    end)
    return found and found.value
  end

  -- @scenario specs/behaviours/http-response-capture.feature: An env-json-key tag stores a JSON response value in a named variable
  it("stores the token field of the response body in the token variable", function()
    FS.write_file(GLOBALS.BODY_FILE, '{"token": "abc"}')
    open_http("req.http", { "# @env-json-key token token", "GET https://api.example.com/login" })

    local request = parser.parse()
    INTERNAL.env_json_key(tag_value(request, "env-json-key"), { body = FS.read_file(GLOBALS.BODY_FILE) })

    assert.is_same("abc", DB.find_unique("env").token)
  end)

  -- @scenario specs/behaviours/http-response-capture.feature: An env-header-key tag stores a header value and a failed lookup logs an error
  it("stores the X-Session header value in the session variable", function()
    FS.write_file(GLOBALS.HEADERS_FILE, "HTTP/1.1 200 OK\nX-Session: s-1\n\n")
    open_http("req.http", { "# @env-header-key session X-Session", "GET https://api.example.com/login" })

    local request = parser.parse()
    INTERNAL.env_header_key(tag_value(request, "env-header-key"))

    assert.is_same("s-1", DB.find_unique("env").session)
  end)

  -- @scenario specs/behaviours/http-response-capture.feature: An env-header-key tag stores a header value and a failed lookup logs an error
  it("logs an error and sets no session variable when the header is missing", function()
    FS.write_file(GLOBALS.HEADERS_FILE, "HTTP/1.1 200 OK\nContent-Type: text/plain\n\n")
    open_http("req.http", { "# @env-header-key session X-Session", "GET https://api.example.com/login" })

    local request = parser.parse()
    INTERNAL.env_header_key(tag_value(request, "env-header-key"))

    assert.is_nil(DB.find_unique("env").session)
    assert.is_true(shown_has("Header not found"))
  end)
end)
