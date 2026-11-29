-- Unit coverage for lua/kulala/parser/string_variables_parser.lua: the expansion of a variable whose value is empty.
local StringVariablesParser = require("kulala.parser.string_variables_parser")

describe("string variables parser", function()
  it("expands a variable with an empty value to nothing, and keeps the text around it", function()
    local parsed = StringVariablesParser.parse("a{{empty}}b", { empty = "" }, {}, true)

    assert.is_same("ab", parsed)
  end)
end)
