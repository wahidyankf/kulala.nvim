-- Unit binding for proto-diagnostics.feature (contract C13). The request block is parsed by a fake tree-sitter parser
-- that builds the tree of a request with a # @name metadata line and one ERROR node, so no parser library is loaded.
-- The buffers are scratch buffers, and the diagnostics are read back from vim.diagnostic.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Diagnostics = require("kulala.cmd.diagnostics")

-- A node of the fake tree: its type, its text, the row it sits on, its fields and its children.
local function fake_node(kind, row, text, children, fields)
  local node = { kind = kind, row = row, text = text, children = children or {}, fields = fields or {} }

  node.type = function()
    return kind
  end
  node.range = function()
    return row, 0, row, #text
  end
  node.field = function(_, name)
    return node.fields[name] or {}
  end
  node.iter_children = function()
    local next_child = 0
    return function()
      next_child = next_child + 1
      return node.children[next_child]
    end
  end
  node.parent = function()
    return node.parent_node
  end

  for _, child in ipairs(node.children) do
    child.parent_node = node
  end

  return node
end

-- A parser for the lines of the buffer: "# @name <name>" is metadata of the section, and a line with "bad" is an ERROR
-- node inside the request that follows it, as the request grammar reports invalid syntax.
local function fake_parser(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local section_children = {}
  local request_children = {}

  for row, line in ipairs(lines) do
    local name = line:match("^# @name (%S+)$")
    if name then
      table.insert(
        section_children,
        fake_node("metadata", row - 1, line, {}, {
          name = { fake_node("identifier", row - 1, "name") },
          value = { fake_node("value", row - 1, name) },
        })
      )
    elseif line:find("bad", 1, true) then
      table.insert(request_children, fake_node("ERROR", row - 1, line))
    end
  end

  table.insert(section_children, fake_node("request", 1, "GET", request_children))
  local root = fake_node("document", 0, "", { fake_node("section", 0, "", section_children) })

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

local function messages(buf)
  return vim.tbl_map(
    ---@param diag vim.Diagnostic
    function(diag)
      return diag.message
    end,
    vim.diagnostic.get(buf)
  )
end

describe("Syntax diagnostics (unit)", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    CONFIG.get().initialized = true
    stub(vim.treesitter, "get_parser", function(bufnr)
      return fake_parser(bufnr)
    end)
    stub(vim.treesitter, "get_node_text", function(node)
      return node.text
    end)
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
    pcall(vim.api.nvim_clear_autocmds, { group = "KulalaDiagnostics", event = { "TextChanged", "TextChangedI" } })
  end)

  -- @scenario specs/behaviours/proto-diagnostics.feature: A syntax error shows a diagnostic that names the request block
  it("shows the parsing error with the name of the request block that holds it", function()
    local buf = new_buf { "# @name login", "GET https://example.com/login", "bad line here" }

    Diagnostics.setup(buf)

    assert.same({ "Parsing error [in login]" }, messages(buf))
  end)

  -- @scenario specs/behaviours/proto-diagnostics.feature: A syntax error shows a diagnostic that names the request block
  it("marks the parsing error as an error", function()
    local buf = new_buf { "# @name login", "GET https://example.com/login", "bad line here" }

    Diagnostics.setup(buf)

    assert.equal(vim.diagnostic.severity.ERROR, vim.diagnostic.get(buf)[1].severity)
  end)
end)
