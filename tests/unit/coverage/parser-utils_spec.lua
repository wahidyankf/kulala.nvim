local ParserUtils = require("kulala.parser.utils")

local assert = require("luassert")

describe("kulala.parser.utils", function()
  describe("get_meta_tag", function()
    local request = { metadata = { { name = "Name", value = "login" }, { name = "Tags", value = "smoke" } } }

    it("returns the value of a meta tag, matching its name without case", function()
      assert.equal("login", ParserUtils.get_meta_tag(request, "name"))
    end)

    it("returns nil when the request has no such meta tag", function()
      assert.is_nil(ParserUtils.get_meta_tag(request, "missing"))
    end)
  end)

  describe("contains_header", function()
    local headers = { ["Content-Type"] = "application/json", Accept = "*/*" }

    it("finds a header by its name, without case, when no value is given", function()
      assert.is_true(ParserUtils.contains_header(headers, "content-type"))
    end)

    it("reports a header that is absent", function()
      assert.is_false(ParserUtils.contains_header(headers, "x-missing"))
    end)

    it("requires the value to match when one is given", function()
      assert.is_true(ParserUtils.contains_header(headers, "accept", "*/*"))
      assert.is_false(ParserUtils.contains_header(headers, "accept", "text/html"))
    end)
  end)

  describe("get_header", function()
    local headers = { ["Content-Type"] = "application/json" }
    local exact = { ["content-type"] = "application/json" }

    it("returns the name and value, without case, when only the name is given", function()
      assert.are.same({ "Content-Type", "application/json" }, { ParserUtils.get_header(headers, "content-type") })
    end)

    it("matches the value without case", function()
      assert.are.same(
        { "Content-Type", "application/json" },
        { ParserUtils.get_header(headers, "content-type", "APPLICATION/JSON") }
      )
    end)

    it("returns nil for a header that is absent", function()
      assert.is_nil(ParserUtils.get_header(headers, "accept"))
    end)

    it("returns the name and value of an exact name when case is kept", function()
      assert.are.same(
        { "content-type", "application/json" },
        { ParserUtils.get_header(exact, "content-type", nil, true) }
      )
    end)

    it("matches the value exactly when case is kept", function()
      assert.are.same(
        { "content-type", "application/json" },
        { ParserUtils.get_header(exact, "content-type", "application/json", true) }
      )
    end)

    it("returns nil when the name is not written exactly and case is kept", function()
      assert.is_nil(ParserUtils.get_header(headers, "content-type", nil, true))
    end)

    it("returns nil when the value differs in case and case is kept", function()
      assert.is_nil(ParserUtils.get_header(exact, "content-type", "Application/JSON", true))
    end)
  end)
end)
