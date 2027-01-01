-- End-to-end examples for the external formatter tools. The whole buffer is formatted by the real formatter in this
-- Neovim, which runs the real xmllint, oxfmt, stylua and jq binaries on the body and script blocks. A tool that is
-- not installed is shown by an empty PATH folder, so the plugin finds no executable of that name.
local Formatter = require("kulala.formatter.formatter")
local helper = require("e2e.helper")

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

-- Formats the buffer as the editor does: Formatter.format returns the text edits, and the editor applies them.
-- The separator line above the body moves the body to buffer line 5, the line the error reports.
local function format_buffer()
  local buf = vim.api.nvim_get_current_buf()
  local edits = Formatter.format(buf)
  if edits and #edits > 0 then vim.lsp.util.apply_text_edits(edits, buf, "utf-8") end
end

local function with_path(value, body)
  local saved = vim.env.PATH
  vim.env.PATH = value
  local ok, err = pcall(body)
  vim.env.PATH = saved
  assert(ok, err)
end

describe("end-to-end: external formatter tools", function()
  local scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(nil, scratch)
    scratch = nil
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: An XML body is pretty-printed with xmllint when xmllint is installed
  it("pretty-prints an XML body with the real xmllint", function()
    scratch = helper.open_http_file {
      "POST https://api.example.com/xml",
      "Content-Type: application/xml",
      "",
      "<a><b>1</b></a>",
    }

    format_buffer()

    ---@param line string
    assert.is_truthy(vim.iter(lines_of(0)):find(function(line)
      return line:match("^%s+<b>1</b>$") ~= nil
    end))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A GraphQL body is pretty-printed with oxfmt when oxfmt is installed
  it("prints a GraphQL body over several lines with the real oxfmt", function()
    scratch =
      helper.open_http_file { "GRAPHQL https://api.example.com/graphql", "", "query {", "users { id", "name }", "}" }
    local before = #lines_of(0)

    format_buffer()

    assert.is_true(#lines_of(0) > before)
    ---@param line string
    assert.is_truthy(vim.iter(lines_of(0)):find(function(line)
      return line:match("^%s+users") ~= nil
    end))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: Each script block is formatted by the tool for its language
  it("formats a Lua script block with stylua and a JavaScript script block with prettier", function()
    scratch = helper.open_http_file {
      "GET https://api.example.com/scripts",
      "",
      "> {%",
      "-- lua",
      "local a=1",
      "%}",
      "",
      "> {%",
      "const a=1",
      "%}",
    }

    format_buffer()

    local text = table.concat(lines_of(0), "\n")
    assert.is_truthy(text:find("local a = 1", 1, true))
    assert.is_truthy(text:find("const a = 1;", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: Invalid JSON prints a formatter error with the 1-based line and keeps the body
  it("prints a formatter error with the 1-based line for invalid JSON and keeps the body", function()
    scratch = helper.open_http_file {
      "POST https://api.example.com/items",
      "Content-Type: application/json",
      "",
      "{ bad json",
    }
    local notices = helper.record_log()

    format_buffer()

    ---@param notice kulala.test.Notice
    assert.is_truthy(vim.iter(notices):find(function(notice)
      return notice.message:find("Formatter error for json at line 5", 1, true) ~= nil
    end))
    assert.is_truthy(vim.tbl_contains(lines_of(0), "{ bad json"))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A missing jq prints a failed-to-start message for json
  it("prints a failed-to-start message for json when jq is not installed", function()
    scratch = helper.open_http_file { "POST https://api.example.com/items", "Content-Type: application/json", "", "{}" }
    local notices = helper.record_log()
    local empty = vim.fn.tempname()
    vim.fn.mkdir(empty, "p")

    with_path(empty, function()
      format_buffer()
    end)

    ---@param notice kulala.test.Notice
    assert.is_truthy(vim.iter(notices):find(function(notice)
      return notice.message:find("Failed to start formatter for json", 1, true) ~= nil
    end))
    vim.fn.delete(empty, "rf")
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A missing formatter tool leaves the text unchanged and shows a warning
  it("leaves the XML body unchanged and warns when xmllint is not installed", function()
    scratch = helper.open_http_file { "POST https://api.example.com/xml", "Content-Type: application/xml", "", "<a/>" }
    local notices = helper.record_log()
    local empty = vim.fn.tempname()
    vim.fn.mkdir(empty, "p")

    with_path(empty, function()
      format_buffer()
    end)

    assert.is_truthy(vim.tbl_contains(lines_of(0), "<a/>"))
    ---@param notice kulala.test.Notice
    assert.is_truthy(vim.iter(notices):find(function(notice)
      return notice.message:find("Formatting failed: xmllint is not available.", 1, true) ~= nil
    end))
    vim.fn.delete(empty, "rf")
  end)
end)
