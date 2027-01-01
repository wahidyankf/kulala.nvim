-- Unit binding for cli-diagnostics.feature.
-- Hermetic: the request block is parsed by a fake tree-sitter parser that marks the lines the test breaks, so no parser
-- library is loaded. The buffers are scratch buffers, and the import is read through the doubles' file system.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Diagnostics = require("kulala.cmd.diagnostics")
local Doc = require("kulala.parser.document")

-- A parser that reports an ERROR node on each line with "!!" in it, as the request grammar reports invalid syntax.
local function fake_parser(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local children = {}
  for index, line in ipairs(lines) do
    if line:find("!!", 1, true) then
      table.insert(children, {
        type = function()
          return "ERROR"
        end,
        range = function()
          return index - 1, 0, index - 1, #line
        end,
        iter_children = function()
          return function() end
        end,
      })
    end
  end

  local root = {
    type = function()
      return "document"
    end,
    range = function()
      return 0, 0, 0, 0
    end,
    iter_children = function()
      local next_child = 0
      return function()
        next_child = next_child + 1
        return children[next_child]
      end
    end,
  }

  return {
    parse = function()
      return { {
        root = function()
          return root
        end,
      } }
    end,
  }
end

local function new_buf(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  table.insert(D.bufs, buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  return buf
end

local function parser_messages(buf)
  return vim.tbl_map(
    ---@param diag vim.Diagnostic
    function(diag)
      return diag.lnum
    end,
    vim
      .iter(vim.diagnostic.get(buf))
      ---@param diag vim.Diagnostic
      :filter(function(diag)
        return diag.message:find("Parsing error", 1, true) ~= nil
      end)
      :totable()
  )
end

describe("Syntax diagnostics and missing file warnings (unit)", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    CONFIG.get().initialized = true
    stub(vim.treesitter, "get_parser", function(bufnr)
      return fake_parser(bufnr)
    end)
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
    pcall(vim.api.nvim_clear_autocmds, { group = "KulalaDiagnostics", event = { "TextChanged", "TextChangedI" } })
  end)

  -- @scenario specs/behaviours/cli-diagnostics.feature: A broken request block is marked with a parsing error while the text changes
  it("marks the broken line with a Parsing error and marks a new broken line once the text changes", function()
    local buf = new_buf { "GET https://example.com/a", "!! not valid", "", "GET https://example.com/b" }
    Diagnostics.setup(buf)
    assert.same({ 1 }, parser_messages(buf))
    assert.equal(vim.diagnostic.severity.ERROR, vim.diagnostic.get(buf)[1].severity)

    vim.api.nvim_buf_set_lines(buf, 3, 3, false, { "!! also broken" })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })

    assert.same({ 1, 3 }, parser_messages(buf))
  end)

  -- @scenario specs/behaviours/cli-diagnostics.feature: An import of a missing file shows a warning on the import line
  it("shows a warning on the import line when the imported file is missing", function()
    local buf = new_buf { "import ./shared.http", "GET https://example.com/status" }
    vim.api.nvim_buf_set_name(buf, "/ws/http/main.http")
    DB.set_current_buffer(buf)
    D.cur_dir = "/ws/http"

    Doc.get_document(vim.api.nvim_buf_get_lines(buf, 0, -1, false))

    local warnings = vim
      .iter(vim.diagnostic.get(buf))
      ---@param diag vim.Diagnostic
      :filter(function(diag)
        return diag.message:find("was not found.", 1, true) ~= nil
      end)
      :totable()
    assert.equal(1, #warnings, vim.inspect(vim.diagnostic.get(buf)))
    assert.is_true(warnings[1].message:find("The file '/ws/http/shared.http' was not found.", 1, true) ~= nil)
    assert.equal(vim.diagnostic.severity.WARN, warnings[1].severity)
    assert.equal(0, warnings[1].lnum)
  end)
end)
