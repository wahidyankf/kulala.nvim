local Str = require("kulala.utils.string")

local assert = require("luassert")

describe("kulala.utils.string url_decode", function()
  it("returns nil for nil", function()
    assert.is_nil(Str.url_decode(nil))
  end)

  it("returns text without escapes unchanged", function()
    assert.equal("plain-text", Str.url_decode("plain-text"))
  end)

  it("decodes percent escapes and plus signs into their characters", function()
    assert.equal("A B C", Str.url_decode("%41%20B+C"))
  end)

  it("leaves a percent sign that is not followed by two hex digits as it is", function()
    assert.equal("100%zz", Str.url_decode("100%zz"))
  end)

  it("reads back what url_encode wrote", function()
    assert.equal("a b/c?d", Str.url_decode(Str.url_encode("a b/c?d")))
  end)
end)
