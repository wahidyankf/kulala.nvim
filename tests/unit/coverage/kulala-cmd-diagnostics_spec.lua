-- Unit coverage for lua/kulala/cmd/diagnostics.lua: clearing the diagnostics of one type from a buffer. The
-- diagnostics live in the editor's namespace for the buffer, so the test reads them back with vim.diagnostic.get.
local D = require("unit.behaviours.doubles")
local Diagnostics = require("kulala.cmd.diagnostics")

describe("kulala diagnostics", function()
  local snapshot
  local buf

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    buf = vim.api.nvim_create_buf(false, true)
    D.bufs[#D.bufs + 1] = buf
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "GET https://api.test/x" })
  end)

  after_each(function()
    vim.diagnostic.reset(nil, buf)
    snapshot:revert()
    D.reset()
  end)

  it("removes the parser diagnostics of a buffer when it clears that type", function()
    Diagnostics.add_diagnostics(buf, "Bad request", nil, 0, 0, 0, 3)
    assert.is_same(1, #vim.diagnostic.get(buf))

    Diagnostics.clear_diagnostics(buf, "parser")

    assert.is_same({}, vim.diagnostic.get(buf))
  end)
end)
