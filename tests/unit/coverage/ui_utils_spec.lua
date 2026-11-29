-- Unit coverage of kulala.ui.utils: the highlight of a column that spans several lines.
-- The highlights are extmarks of a namespace of the test; no file or process is touched.
local UI_utils = require("kulala.ui.utils")

describe("kulala.ui.utils highlight_column", function()
  local snapshot
  local buf
  local ns = vim.api.nvim_create_namespace("kulala_unit_highlight_column")

  before_each(function()
    snapshot = assert:snapshot()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "0123456789", "abcdefghij", "ABCDEFGHIJ", "klmnopqrst" })
  end)

  after_each(function()
    snapshot:revert()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("highlights the same columns on every line from the start line to the end line", function()
    UI_utils.highlight_column(buf, ns, { 0, 2 }, { 2, 4 }, "Search", 2)

    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    local rows = {}
    for _, mark in ipairs(marks) do
      assert.are.equal("Search", mark[4].hl_group)
      assert.are.equal(2, mark[4].priority)
      table.insert(rows, mark[2])
    end
    assert.are.same({ 0, 1, 2 }, rows)
  end)
end)
