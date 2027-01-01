-- End-to-end examples for the import command. Each test runs lua/cli/kulala_cli.lua as its own Neovim process. The
-- converter is the pinned kulala-fmt that the test runtime links into its cache, so each conversion is a real process
-- that reads a real collection file and writes the HTTP request text beside it.
local cli = require("e2e.cli_helper")
local helper = require("e2e.helper")

local POSTMAN = [[
{
  "info": { "name": "Shop", "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json" },
  "item": [ { "name": "Get users", "request": { "method": "GET", "url": { "raw": "https://api.example.com/users" } } } ]
}
]]

local OPENAPI = [[
openapi: 3.0.0
info:
  title: Shop
  version: "1"
paths:
  /users:
    get:
      summary: Get users
      responses:
        "200":
          description: ok
]]

local BRUNO_REQUEST = [[
meta {
  name: Get users
  type: http
  seq: 1
}

get {
  url: https://api.example.com/users
  body: none
  auth: none
}
]]

-- The HTTP request files that the conversion wrote into a folder, leaving out the input files.
local function converted_in(dir, inputs)
  local written = {}
  for _, path in ipairs(vim.fn.glob(dir .. "/*.http", false, true)) do
    if not vim.tbl_contains(inputs, path) then written[#written + 1] = path end
  end
  return written
end

describe("end-to-end: CLI import of collections", function()
  local scratch

  after_each(function()
    helper.finish(nil, scratch)
    scratch = nil
  end)

  -- @scenario specs/behaviours/cli-import.feature: The import command converts a collection named with the from option
  it("converts a collection named with the from option into HTTP request text", function()
    scratch = cli.scratch { ["collection.json"] = vim.split(POSTMAN, "\n") }
    local input = scratch .. "/collection.json"

    local result = cli.run { "import", input, "-f", "postman" }

    local written = converted_in(scratch, { input })
    assert.are.equal(0, result.code)
    assert.are.equal(1, #written)
    local text = table.concat(vim.fn.readfile(written[1]), "\n")
    assert.is_truthy(text:find("GET https://api.example.com/users", 1, true))
  end)

  -- @scenario specs/behaviours/cli-import.feature: Without the from option a JSON input is read as a Postman collection
  it("reads a JSON input as a Postman collection when no from option is given", function()
    scratch = cli.scratch { ["collection.json"] = vim.split(POSTMAN, "\n") }
    local input = scratch .. "/collection.json"

    local result = cli.run { "import", input }

    assert.is_truthy(result.text:find("Converted PostMan Collection", 1, true))
    assert.are.equal(1, #converted_in(scratch, { input }))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A yaml or yml input is always read as OpenAPI whatever the from option says
  it("reads a yaml input as an OpenAPI document whatever the from option says", function()
    scratch = cli.scratch { ["api.yaml"] = vim.split(OPENAPI, "\n") }
    local input = scratch .. "/api.yaml"

    local result = cli.run { "import", input, "-f", "postman" }

    local written = converted_in(scratch, { input })
    assert.is_truthy(result.text:find("OpenAPI", 1, true))
    assert.are.equal(1, #written)
    assert.is_truthy(table.concat(vim.fn.readfile(written[1]), "\n"):find("/users", 1, true))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A bruno input imports its folder as a Bruno collection
  it("imports a bruno folder as a Bruno collection", function()
    scratch = cli.scratch {
      ["shop.bruno/bruno.json"] = { '{ "version": "1", "name": "shop", "type": "collection" }' },
      ["shop.bruno/get-users.bru"] = vim.split(BRUNO_REQUEST, "\n"),
    }
    local input = scratch .. "/shop.bruno"

    local result = cli.run({ "import", input }, { cwd = scratch })

    assert.is_truthy(result.text:find("Bruno", 1, true))
    ---@param path string
    assert.is_truthy(vim.iter(converted_in(scratch, {})):find(function(path)
      return table.concat(vim.fn.readfile(path), "\n"):find("https://api.example.com/users", 1, true)
    end))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A successful import prints the converter summary
  it("prints the converter summary after a successful import", function()
    scratch = cli.scratch { ["collection.json"] = vim.split(POSTMAN, "\n") }

    local result = cli.run { "import", scratch .. "/collection.json" }

    assert.are.equal(0, result.code)
    assert.is_truthy(result.text:find("Converted PostMan Collection", 1, true))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A converter failure prints a Formatter error with the converter error text
  it("prints a Formatter error with the converter error text for an input that is not a collection", function()
    scratch = cli.scratch { ["broken.json"] = { "{ not a collection" } }

    local result = cli.run { "import", scratch .. "/broken.json" }

    assert.is_truthy(result.text:find("Formatter error:", 1, true))
  end)
end)
