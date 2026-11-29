-- Unit coverage for lua/kulala/utils/json.lua: the encoder with sorted keys, which the export and the formatters use
-- to write the same text for the same table.
local Json = require("kulala.utils.json")

describe("json encoder", function()
  it("writes the keys of an object in sorted order when the sort option is set", function()
    local text = Json.encode({ b = 1, a = { d = true, c = "x" } }, { sort = true })

    assert.is_same('{"a": {"c": "x", "d": true}, "b": 1}', text)
  end)
end)
