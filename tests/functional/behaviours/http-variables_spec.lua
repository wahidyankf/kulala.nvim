-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local h = require("test_helper")
local parser = require("kulala.parser.request")

-- Real files and a real buffer: each .http file is written to a temp folder and opened, so relative paths, body temp
-- files and the environment file are read from disk as they are for a user. No network: curl is never started.

local function read_bytes(path)
  return table.concat(vim.fn.readfile(path, "b"), "\n")
end

local function body_of(request)
  return request.body_temp_file ~= "" and read_bytes(request.body_temp_file) or nil
end

describe("HTTP variables (integration)", function()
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

  for _, name in ipairs { "base_url", "api-key", "retry2" } do
    -- @scenario specs/behaviours/http-variables.feature: An @name=value line sets a variable usable in later references
    it("sets " .. name .. " from an @name=value line and expands it later", function()
      open_http("req.http", {
        "@" .. name .. "=sample",
        "POST https://api.example.com/echo",
        "Content-Type: text/plain",
        "",
        "{{" .. name .. "}}",
      })

      assert.is_same("sample", body_of(parser.parse()))
    end)
  end

  -- @scenario specs/behaviours/http-variables.feature: A variable value may refer to another variable and expands fully
  it("expands a variable value that refers to another variable", function()
    open_http("req.http", {
      "@first={{second}}",
      "@second=done",
      "POST https://api.example.com/echo",
      "Content-Type: text/plain",
      "",
      "{{first}}",
    })

    assert.is_same("done", body_of(parser.parse()))
  end)

  -- @scenario specs/behaviours/http-variables.feature: A nested environment value is read with dotted names
  it("reads a nested environment value with a dotted name from the environment file", function()
    FS.write_file(dir .. "/http-client.env.json", vim.json.encode { dev = { a = { b = { c = "deep" } } } })
    vim.g.kulala_selected_env = "dev"
    open_http("req.http", { "POST https://api.example.com/echo", "Content-Type: text/plain", "", "{{a.b.c}}" })

    assert.is_same("deep", body_of(parser.parse()))
  end)

  -- @scenario specs/behaviours/http-variables.feature: An unknown variable is sent unchanged and an info note is logged
  it("sends an unknown variable unchanged and shows an info note", function()
    open_http("req.http", { "POST https://api.example.com/echo", "Content-Type: text/plain", "", "{{missingName}}" })

    assert.is_same("{{missingName}}", body_of(parser.parse()))
    assert.is_true(shown_has("was not found"))
  end)

  -- @scenario specs/behaviours/http-variables.feature: An environment value wins over a file variable of the same name
  it("uses the environment value of a name that the file also sets", function()
    FS.write_file(dir .. "/http-client.env.json", vim.json.encode { dev = { host = "https://prod.example.com" } })
    vim.g.kulala_selected_env = "dev"
    open_http("req.http", { "@host=https://local.example.com", "GET {{host}}/status" })

    local request = assert(parser.parse())

    assert.is_same("https://prod.example.com/status", request.cmd[#request.cmd])
  end)

  -- @scenario specs/behaviours/http-variables.feature: A variables_scope of request keeps variables to their own request
  -- @scenario specs/behaviours/editor-config-requests.feature: variables_scope decides which requests see a variable set earlier
  it("keeps a variable of one request out of the next request", function()
    set_option("variables_scope", "request")
    open_http("req.http", {
      "@token=abc",
      "POST https://api.example.com/a",
      "###",
      "POST https://api.example.com/b",
      "Content-Type: text/plain",
      "",
      "{{token}}",
    })
    h.send_keys("3j")

    local request = assert(parser.parse())

    assert.is_same("https://api.example.com/b", request.url)
    assert.is_same("{{token}}", body_of(request))
  end)
end)
