-- Unit coverage of kulala.ui.float: the buffer options that a floating window sets on its buffer.
-- The floating window is an in-memory editor window that the test closes again.
local Float = require("kulala.ui.float")

describe("kulala.ui.float create", function()
  local floats = {}

  after_each(function()
    for _, float in ipairs(floats) do
      float.close()
    end
    floats = {}
  end)

  it("sets the buffer options it is given on the floating buffer", function()
    local float = Float.create({ "hello" }, { relative = "editor", bo = { modifiable = false } })
    table.insert(floats, float)

    assert.is_false(vim.bo[float.buf].modifiable)
  end)
end)
