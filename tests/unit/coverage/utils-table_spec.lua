local Table = require("kulala.utils.table")

local assert = require("luassert")

describe("kulala.utils.table", function()
  describe("slice", function()
    it("copies the items from the first index to the last, inclusive", function()
      assert.are.same({ "b", "c" }, Table.slice({ "a", "b", "c", "d" }, 2, 3))
    end)

    it("runs to the end of the list when the bounds are omitted", function()
      assert.are.same({ "a", "b", "c" }, Table.slice { "a", "b", "c" })
    end)

    it("clamps a first index below one and a last index past the end", function()
      assert.are.same({ "a", "b" }, Table.slice({ "a", "b" }, -4, 9))
    end)

    it("leaves the source list unchanged", function()
      local source = { 1, 2, 3 }
      Table.slice(source, 1, 2)
      assert.are.same({ 1, 2, 3 }, source)
    end)
  end)

  describe("filter", function()
    it("returns a value that is not a table unchanged", function()
      assert.equal("text", Table.filter("text", "id"))
    end)

    it("removes the named keys at every depth", function()
      local item = { id = 1, name = "a", nested = { id = 2, value = "b" } }
      assert.are.same({ name = "a", nested = { value = "b" } }, Table.filter(item, "id"))
    end)

    it("accepts a list of keys", function()
      assert.are.same({ c = 3 }, Table.filter({ a = 1, b = 2, c = 3 }, { "a", "b" }))
    end)

    it("drops a nested table that is empty once its keys are removed", function()
      assert.are.same({ keep = "x" }, Table.filter({ keep = "x", gone = { id = 1 } }, "id"))
    end)
  end)
end)
