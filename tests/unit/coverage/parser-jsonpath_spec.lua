local JsonPath = require("kulala.parser.jsonpath")

local assert = require("luassert")

local BODY = '{"items":[{"id":"first"},{"id":"second"}],"meta":{"count":2},"flag":false}'

describe("kulala.parser.jsonpath", function()
  it("reads a value at a nested key of a JSON string", function()
    assert.equal(2, JsonPath.parse(BODY, "$.meta.count"))
  end)

  it("reads an array element by its zero-based index", function()
    assert.equal("second", JsonPath.parse(BODY, "$.items.1.id"))
  end)

  it("reads from a body that is already a table", function()
    assert.equal("first", JsonPath.parse({ items = { { id = "first" } } }, "$.items.0.id"))
  end)

  it("returns nil for an array index past the end", function()
    assert.is_nil(JsonPath.parse(BODY, "$.items.5.id"))
  end)

  it("returns nil for a key that is not in the body", function()
    assert.is_nil(JsonPath.parse(BODY, "$.missing"))
  end)

  it("returns nil when the path continues below a scalar value", function()
    assert.is_nil(JsonPath.parse(BODY, "$.meta.count.deeper"))
  end)

  it("keeps a false value found at the path", function()
    assert.is_false(JsonPath.parse(BODY, "$.flag"))
  end)

  it("keeps a false element found at the index", function()
    assert.is_false(JsonPath.parse('{"list":[false]}', "$.list.0"))
  end)
end)
