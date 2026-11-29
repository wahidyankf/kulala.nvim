-- End-to-end examples for specs/behaviours/cli-formatter.feature: the JSON bodies are formatted by the real jq binary that
-- the plugin starts, so the keys are sorted by a real process, not by a stand-in.
local Formatter = require("kulala.formatter.formatter")
local helper = require("e2e.helper")

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

-- Formats the whole buffer as the editor does: Formatter.format returns the text edits, and the editor applies them.
local function format_buffer()
  local buf = vim.api.nvim_get_current_buf()
  local edits = Formatter.format(buf)
  if edits and #edits > 0 then vim.lsp.util.apply_text_edits(edits, buf, "utf-8") end
end

local function line_index(pattern)
  for i, line in ipairs(lines_of(0)) do
    if line:find(pattern, 1, true) then return i end
  end
end

describe("end-to-end: HTTP buffer formatting with jq", function()
  local scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(nil, scratch)
    scratch = nil
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: A JSON body is pretty-printed with its keys sorted
  it("prints a JSON body over several lines with the key a before the key b", function()
    scratch = helper.open_http_file {
      "POST https://api.example.com/items",
      "Content-Type: application/json",
      "",
      '{"b": 1, "a": {"d": 2, "c": 3}}',
    }

    format_buffer()

    local a, b = line_index('"a"'), line_index('"b"')
    assert.is_not_nil(a, table.concat(lines_of(0), "\n"))
    assert.is_not_nil(b, table.concat(lines_of(0), "\n"))
    assert.is_true(#lines_of(0) > 4, table.concat(lines_of(0), "\n"))
    assert.is_true(a < b, "the key a is not printed before the key b")
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: Unquoted variables in a JSON body get quotes
  it("puts quotes around an unquoted variable in a JSON body", function()
    scratch = helper.open_http_file {
      "POST https://api.example.com/items",
      "Content-Type: application/json",
      "",
      '{"id": {{userId}}}',
    }

    format_buffer()

    assert.is_not_nil(line_index('"id": "{{userId}}"'), table.concat(lines_of(0), "\n"))
  end)
end)
