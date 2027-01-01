-- Unit coverage for lua/kulala/parser/document.lua: the requests that a document holds. Documents are given as lines,
-- or read from a scratch buffer whose name and cursor the test sets; the file system is the double of
-- tests/unit/behaviours/doubles.lua.
local D = require("unit.behaviours.doubles")
local Db = require("kulala.db")
local Doc = require("kulala.parser.document")
local Logger = require("kulala.logger")

-- A request block as the parser builds it, with no URL and no scripts, for a list that the test builds by hand.
local function block(name, url, nested)
  local shared = {
    name = "Shared",
    variables = {},
    metadata = {},
    headers = {},
    nested_requests = {},
    scripts = {
      pre_request = { inline = {}, files = {} },
      post_request = { inline = {}, files = {} },
    },
  }
  return {
    name = name,
    url = url,
    method = "GET",
    headers = {},
    variables = {},
    metadata = {},
    shared = shared,
    scripts = vim.deepcopy(shared.scripts),
    nested_requests = nested or {},
    start_line = 1,
    end_line = 2,
  }
end

-- A scratch buffer that holds the lines and is the current buffer, which the document parser and getline read.
local function show(lines, name)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  if name then vim.api.nvim_buf_set_name(buf, name) end
  vim.api.nvim_set_current_buf(buf)
  Db.set_current_buffer(buf)
  return buf
end

describe("document parser", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  it("keeps a variables-only block as the shared request of the document", function()
    local requests = assert(Doc.get_document { "### Vars", "@token = abc" })

    assert.is_same(1, #requests)
    assert.is_same("abc", requests[1].variables.token)
  end)

  it("parses the request inside a fenced code block that holds the cursor in a non-HTTP file", function()
    show({ "# Notes", "```http", "### Req", "GET https://api.test/x", "```", "after" }, "/unit/p/notes.md")
    vim.api.nvim_win_set_cursor(0, { 4, 0 })

    local requests = assert(Doc.get_document())

    assert.is_same(1, #requests)
    assert.is_same("https://api.test/x", requests[1].url)
  end)

  it("parses only the current line of a non-HTTP file when its fenced code block has no closing fence", function()
    show(
      { "```http", "### One", "GET https://api.test/one", "", "### Two", "GET https://api.test/two" },
      "/unit/p/notes.md"
    )
    vim.api.nvim_win_set_cursor(0, { 3, 0 })

    local requests = assert(Doc.get_document())

    assert.is_same(1, #requests)
    assert.is_same("https://api.test/one", requests[1].url)
  end)

  it("infers a text/csv content type for a body that includes a CSV file", function()
    D.files["/unit/p/data.csv"] = "a,b\n1,2\n"

    local requests = assert(Doc.get_document { "### Upload", "POST https://api.test/upload", "", "< /unit/p/data.csv" })

    assert.is_same("text/csv", requests[1].headers["Content-Type"])
  end)

  it("expands a run command that names an earlier request into that request", function()
    local lines = { "### Child", "GET https://api.test/child", "", "### Parent", "run #Child" }
    show(lines, "/unit/p/chain.http")
    local requests = Doc.get_document(lines)

    local nested = Doc.get_request_at(assert(requests), 5)

    assert.is_same(1, #nested)
    assert.is_same("Child", nested[1].name)
    assert.is_same("https://api.test/child", nested[1].url)
  end)

  it("expands a run line into the nested request of the block that holds the line", function()
    show({ "### Parent", "run #Child" }, "/unit/p/chain.http")
    local child = block("Child", "https://api.test/child")
    local parent = block("Parent", nil, { child })

    local nested = Doc.get_request_at({ parent }, 2)

    assert.is_same(1, #nested)
    assert.is_same("Child", nested[1].name)
    assert.is_same("https://api.test/child", nested[1].url)
  end)

  it("records the request line of a request on the first line as that line", function()
    local requests = assert(Doc.get_document { "GET https://api.test/a" })

    assert.is_same(1, requests[1].request_line)
  end)

  it("returns no requests for an empty list, without logging a parse error", function()
    local stubbed = assert:snapshot()
    local errors = stub(Logger, "error")

    local requests = Doc.get_request_at({}, 0)

    assert.is_same({}, requests)
    assert.stub(errors).was_not_called()
    stubbed:revert()
  end)
end)
