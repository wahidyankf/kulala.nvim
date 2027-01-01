-- Integration binding for cli-diagnostics.feature: a real buffer, the real kulala_http parser, and a real file system.
local DB = require("kulala.db")
local Diagnostics = require("kulala.cmd.diagnostics")
local Doc = require("kulala.parser.document")
local h = require("test_helper")

-- A line that the request grammar rejects, so the parser reports an ERROR node on it.
local BROKEN = "@@@ ### %%%"

local function parse_errors(buf)
  return vim
    .iter(vim.diagnostic.get(buf))
    ---@param diag vim.Diagnostic
    :filter(function(diag)
      return diag.message:find("Parsing error", 1, true) ~= nil
    end)
    :totable()
end

describe("Syntax diagnostics and missing file warnings (integration)", function()
  local dir

  before_each(function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
  end)

  after_each(function()
    h.delete_all_bufs()
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/cli-diagnostics.feature: A broken request block is marked with a parsing error while the text changes
  it("marks the broken lines with a Parsing error while the text changes", function()
    local buf =
      h.create_buf({ "GET https://example.com/a", BROKEN, "", "GET https://example.com/b" }, dir .. "/broken.http")
    Diagnostics.setup(buf)
    local before = parse_errors(buf)
    assert.equal(1, #before)
    assert.equal(1, before[1].lnum)

    vim.api.nvim_buf_set_lines(buf, 3, 3, false, { BROKEN .. " again", "" })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })

    local after = parse_errors(buf)
    assert.equal(1, #after)
    assert.equal(vim.diagnostic.severity.ERROR, after[1].severity)
    assert.equal(1, after[1].lnum)
    assert.is_true(after[1].end_lnum >= 3, vim.inspect(after))
    assert.is_true(before[1].end_lnum < after[1].end_lnum, vim.inspect { before, after })
  end)

  -- @scenario specs/behaviours/cli-diagnostics.feature: An import of a missing file shows a warning on the import line
  it("shows a warning on the import line when the imported file does not exist", function()
    local main = dir .. "/main.http"
    local buf = h.create_buf({ "import ./shared.http", "GET https://example.com/status" }, main)
    DB.set_current_buffer(buf)

    Doc.get_document(vim.api.nvim_buf_get_lines(buf, 0, -1, false), main)

    local warnings = vim
      .iter(vim.diagnostic.get(buf))
      ---@param diag vim.Diagnostic
      :filter(function(diag)
        return diag.message:find("was not found.", 1, true) ~= nil
      end)
      :totable()
    assert.equal(1, #warnings)
    assert.is_not_nil(warnings[1].message:find("The file '" .. dir .. "/shared.http' was not found.", 1, true))
    assert.equal(vim.diagnostic.severity.WARN, warnings[1].severity)
    assert.equal(0, warnings[1].lnum)
  end)
end)
