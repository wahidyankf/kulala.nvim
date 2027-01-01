-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local h = require("test_helper")
local parser = require("kulala.parser.request")

-- Real files and a real buffer: each .http file is written to a temp folder and opened, so relative paths, body temp
-- files and the environment file are read from disk as they are for a user. No network: curl is never started.

local function read_bytes(path)
  return table.concat(vim.fn.readfile(path, "b"), "\n")
end

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

describe("HTTP curl flags (integration)", function()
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

  -- @scenario specs/behaviours/http-curl-flags.feature: Additional curl options are added to every request
  -- @scenario specs/behaviours/editor-config-requests.feature: additional_curl_options adds its flags to every curl run
  it("adds the additional curl options to every request", function()
    set_option("additional_curl_options", { "--compressed" })

    open_http("one.http", { "GET https://api.example.com/one" })
    local first = assert(parser.parse())
    open_http("two.http", { "GET https://api.example.com/two" })
    local second = assert(parser.parse())

    assert.is_true(vim.tbl_contains(first.cmd, "--compressed"))
    assert.is_true(vim.tbl_contains(second.cmd, "--compressed"))
  end)

  -- @scenario specs/behaviours/http-curl-flags.feature: A curl tag adds its flag to the request
  it("passes the body to curl with --data-urlencode", function()
    open_http("req.http", {
      "# @curl-data-urlencode",
      "POST https://api.example.com/form",
      "Content-Type: application/x-www-form-urlencoded",
      "",
      "text=a b",
    })

    local request = assert(parser.parse())

    assert.is_same("text=a b", arg_after(request.cmd, "--data-urlencode"))
    assert.is_same("text=a b", read_bytes(request.body_temp_file))
  end)

  for _, flag in ipairs { "curl-global-insecure", "grpc-global-plaintext" } do
    -- @scenario specs/behaviours/http-curl-flags.feature: Deprecated curl-global and grpc-global flags warn and are ignored
    it("ignores " .. flag .. " and shows a deprecation warning", function()
      open_http("req.http", { "# @" .. flag, "GET https://api.example.com/status" })

      local request = assert(parser.parse())

      assert.is_same("https://api.example.com/status", request.cmd[#request.cmd])
      assert.is_false(vim.tbl_contains(request.cmd, "--insecure"))
      assert.is_true(shown_has("deprecated"))
    end)
  end
end)
