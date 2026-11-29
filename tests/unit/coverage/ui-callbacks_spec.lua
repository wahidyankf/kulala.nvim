local Callbacks = require("kulala.ui.callbacks")

local assert = require("luassert")

describe("kulala.ui.callbacks", function()
  local saved

  before_each(function()
    saved = Callbacks.callbacks
    Callbacks.callbacks = {}
  end)

  after_each(function()
    Callbacks.callbacks = saved
  end)

  it("returns the callbacks registered under a name, in the order they were added", function()
    local first, second = function() end, function() end
    Callbacks.add("on_done", first)
    Callbacks.add("on_done", second)

    local registered = Callbacks.get("on_done")

    assert.equal(2, #registered)
    assert.equal(first, registered[1])
    assert.equal(second, registered[2])
  end)

  it("returns an empty list for a name that nothing registered", function()
    assert.are.same({}, Callbacks.get("never-added"))
  end)
end)
