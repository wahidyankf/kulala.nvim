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

local function read_bytes(path)
  return table.concat(vim.fn.readfile(path, "b"), "\n")
end

describe("HTTP redirect of responses (integration)", function()
  local dir, restore

  local function open_http(name, lines)
    local path = dir .. "/" .. name
    vim.fn.writefile(lines, path)
    vim.cmd.edit(path)
    return path
  end

  local function set_option(key, value)
    table.insert(restore, { key = key, value = CONFIG.options[key] })
    CONFIG.options[key] = value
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

  for _, row in ipairs {
    { redirect = ">> ./out.json", existing = nil },
    { redirect = ">>! ./out.json", existing = "old" },
  } do
    -- @scenario specs/behaviours/http-redirect-response.feature: A redirect line saves the response body to the file it names
    it("saves the response body to out.json for " .. row.redirect, function()
      -- The JSON formatter is an external process; this test checks the file that the redirect writes.
      set_option("format_json_on_redirect", false)
      FS.write_file(GLOBALS.BODY_FILE, '{"status": "ok"}')
      if row.existing then FS.write_file(dir .. "/out.json", row.existing) end
      open_http("req.http", { "GET https://api.example.com/status", row.redirect })

      local request = assert(parser.parse())
      INTERNAL.redirect_response_body_to_file(request.redirect_response_body_to_files)

      assert.is_same('{"status": "ok"}', read_bytes(dir .. "/out.json"))
    end)
  end

  -- @scenario specs/behaviours/http-redirect-response.feature: An existing file without the overwrite redirect is kept and warned about
  it("keeps an existing out.json and shows a warning without the overwrite redirect", function()
    set_option("format_json_on_redirect", false)
    FS.write_file(GLOBALS.BODY_FILE, '{"status": "ok"}')
    FS.write_file(dir .. "/out.json", "old")
    open_http("req.http", { "GET https://api.example.com/status", ">> ./out.json" })

    local request = assert(parser.parse())
    INTERNAL.redirect_response_body_to_file(request.redirect_response_body_to_files)

    assert.is_same("old", read_bytes(dir .. "/out.json"))
    assert.is_true(shown_has("File already exists"))
  end)

  -- @scenario specs/behaviours/http-redirect-response.feature: A function formatter for JSON leaves the redirected response body unformatted
  it("saves the body to out.json unformatted when the JSON formatter is a function", function()
    local contenttypes = vim.deepcopy(CONFIG.options.contenttypes)
    contenttypes["application/json"].formatter = function(body)
      return body:upper()
    end
    set_option("contenttypes", contenttypes)
    set_option("format_json_on_redirect", true)
    FS.write_file(GLOBALS.BODY_FILE, '{"status": "ok"}')
    open_http("req.http", { "GET https://api.example.com/status", ">> ./out.json" })

    local request = assert(parser.parse())
    INTERNAL.redirect_response_body_to_file(request.redirect_response_body_to_files)

    assert.is_same('{"status": "ok"}', read_bytes(dir .. "/out.json"))
  end)
end)
