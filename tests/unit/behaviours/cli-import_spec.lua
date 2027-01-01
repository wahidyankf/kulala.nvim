-- Unit binding for cli-import.feature. The CLI entry point runs under the CLI doubles: its argument list, its output and
-- its host reads. The converter (kulala-fmt through node) is a process, so it is a double that writes the converted text into
-- the in-memory file system and answers with the summary line the converter prints. Opening the converted file is the
-- editor's file open, so it is a double that opens a scratch buffer named as the file, holding its in-memory text.
local D = require("unit.behaviours.doubles")
local Fmt = require("kulala.formatter.fmt")
local X = require("unit.behaviours.cli_doubles")

local CONVERTED = "GET https://example.test/one\n\n###\n\nPOST https://example.test/two"
local FROM_NAME = { postman = "PostMan", openapi = "OpenAPI", bruno = "Bruno" }

local conversions

-- The converter command ends with --from, the format and the path it converts.
local function converter_double(cmd, _, on_exit)
  local from, path = cmd[#cmd - 1], cmd[#cmd]
  table.insert(conversions, { from = from, path = path })

  local out = path:gsub("%.%w+$", "") .. ".http"
  local done
  if path:find("broken", 1, true) then
    done = { code = 1, signal = 0, stdout = "", stderr = "Invalid collection: no item array" }
  else
    D.files[out] = CONVERTED
    done = {
      code = 0,
      signal = 0,
      stdout = ("Converted %s Collection %s to %s\n"):format(FROM_NAME[from], path, out),
      stderr = "",
    }
  end

  if on_exit then on_exit(done) end
  return {
    wait = function()
      return done
    end,
  }
end

-- The editor opens the converted file: a scratch buffer named as the file, holding its in-memory text.
local function open_double(path)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(D.files[path] or "", "\n", { plain = true }))
  vim.api.nvim_buf_set_name(buf, path)
  vim.api.nvim_set_current_buf(buf)
end

local function buffer_text(name)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(buf) == name then
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    end
  end
end

-- What the user reads: every line the logger printed.
local function messages_have(text)
  ---@param message string
  return vim.iter(D.messages):any(function(message)
    return message:find(text, 1, true) ~= nil
  end)
end

describe("cli-import", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    X.install()
    conversions = {}
    stub(Fmt, "check_formatter", true)
    stub(vim, "system", converter_double)
    stub(vim.cmd, "edit", open_double)
  end)

  after_each(function()
    snapshot:revert()
    X.reset()
    D.reset()
  end)

  -- @scenario specs/behaviours/cli-import.feature: The import command converts a collection named with the from option
  it("converts the Postman collection named with the from option into HTTP request text", function()
    D.files["/unit/c/collection.json"] = '{"info":{"name":"Get users"}}'

    X.run { "import", "/unit/c/collection.json", "-f", "postman" }

    assert.is_same({ { from = "postman", path = "/unit/c/collection.json" } }, conversions)
    assert.is_same(CONVERTED, buffer_text("/unit/c/collection.http"))
  end)

  -- @scenario specs/behaviours/cli-import.feature: Without the from option a JSON input is read as a Postman collection
  it("reads a JSON input as a Postman collection when no from option is given", function()
    D.files["/unit/c/collection.json"] = '{"info":{"name":"Get users"}}'

    X.run { "import", "/unit/c/collection.json" }

    assert.is_same({ { from = "postman", path = "/unit/c/collection.json" } }, conversions)
    assert.is_same(CONVERTED, buffer_text("/unit/c/collection.http"))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A yaml or yml input is always read as OpenAPI whatever the from option says
  it("reads a yaml input as OpenAPI even when the from option names postman", function()
    D.files["/unit/api.yaml"] = "openapi: 3.0.0\n"

    X.run { "import", "/unit/api.yaml", "-f", "postman" }

    assert.is_same({ { from = "openapi", path = "/unit/api.yaml" } }, conversions)
    assert.is_same(CONVERTED, buffer_text("/unit/api.http"))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A bruno input imports its folder as a Bruno collection
  it("converts the whole shop.bruno folder as a Bruno collection", function()
    stub(vim.fn, "isdirectory", function(path)
      return path == "/unit/shop.bruno" and 1 or 0
    end)

    X.run { "import", "/unit/shop.bruno" }

    assert.is_same({ { from = "bruno", path = "/unit/shop.bruno" } }, conversions)
    assert.is_same(CONVERTED, buffer_text("/unit/shop.http"))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A successful import prints the converter summary
  it("prints the converter summary after a successful import", function()
    D.files["/unit/c/collection.json"] = "{}"

    local run = X.run { "import", "/unit/c/collection.json" }

    assert.is_true(run.status)
    assert.is_true(messages_have("Converted PostMan Collection"))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A converter failure prints a Formatter error with the converter error text
  it("prints a Formatter error with the converter error text when the conversion fails", function()
    D.files["/unit/c/broken.json"] = "{}"

    X.run { "import", "/unit/c/broken.json" }
    -- the converter's error is logged on a later turn of the event loop, once the process has ended
    vim.wait(3000, function()
      return messages_have("Invalid collection: no item array")
    end, 10)

    assert.is_true(messages_have("Formatter error:"))
    assert.is_true(messages_have("Invalid collection: no item array"))
    assert.is_nil(buffer_text("/unit/c/broken.http"))
  end)
end)
