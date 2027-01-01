-- Integration binding for editor-lsp.feature.
-- The real kulala language server, tree-sitter parser and buffers run on this machine. Only the curl process is replaced,
-- so no request leaves the machine.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local FMT = require("kulala.formatter.fmt")
local h = require("test_helper")
local uri_from_buf = require("test_helper.uri").from_buf

vim.g.mapleader = vim.g.mapleader or "\\" -- the test helper expands <leader> in every map it reads

local DOC = {
  "# @name items",
  "POST https://example.test/items",
  "Content-Type: text/plain",
  "",
  "plain body",
}

local fmt_doubles = {} -- the stubs that the test replaced, reverted after it

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function find_line(lines, text)
  for i, line in ipairs(lines) do
    if line == text then return i end
  end
end

-- Opens a buffer with the given text and filetype, then waits for the language server to attach to it (or not).
local function open_buf(lines, filetype, name)
  local buf = h.create_buf(lines or DOC, name or ("requests." .. filetype))
  vim.bo[buf].filetype = filetype
  vim.api.nvim_set_current_buf(buf)
  return buf
end

local function clients_for(buf)
  return vim.lsp.get_clients { bufnr = buf, name = "kulala" }
end

local function wait_for_client(buf)
  vim.wait(3000, function()
    return #clients_for(buf) > 0
  end, 10)
  return clients_for(buf)[1]
end

local function position(buf, line, character)
  return {
    textDocument = { uri = uri_from_buf(buf) },
    position = { line = line, character = character },
  }
end

-- Asks the attached server, and returns the result of its reply.
local function ask(buf, method, params)
  local replies = vim.lsp.buf_request_sync(buf, method, params, 3000)
  local result
  for _, reply in pairs(replies or {}) do
    if reply.result ~= nil then result = reply.result end
  end
  return result
end

describe("language server for HTTP files (integration)", function()
  before_each(function()
    h.delete_all_maps()
    h.delete_all_bufs()
    DB.global_data.responses = {}
    CONFIG.setup { global_keymaps = false }
  end)

  after_each(function()
    for _, client in ipairs(vim.lsp.get_clients { name = "kulala" }) do
      client:stop(true)
    end
    h.delete_all_maps()
    h.delete_all_bufs()
    CONFIG.setup { global_keymaps = false }
    for _, double in ipairs(fmt_doubles) do
      double:revert()
    end
    fmt_doubles = {}
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: lsp.filetypes decides which buffers start the language server
  it("attaches the language server to an http buffer when lsp.filetypes lists http", function()
    CONFIG.setup { global_keymaps = false, lsp = { filetypes = { "http" } } }

    local buf = open_buf(DOC, "http")

    assert.is_not_nil(wait_for_client(buf))
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: lsp.filetypes decides which buffers start the language server
  it("does not attach the language server to a rest buffer when lsp.filetypes lists only http", function()
    CONFIG.setup { global_keymaps = false, lsp = { filetypes = { "http" } } }

    local buf = open_buf(DOC, "rest")
    vim.wait(300, function()
      return #clients_for(buf) > 0
    end, 10)

    assert.are.equal(0, #clients_for(buf))
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: lsp.on_attach runs the configured function for the attached buffer
  it("runs the configured on_attach function with the http buffer when the server attaches", function()
    local attached = {}
    CONFIG.setup {
      global_keymaps = false,
      lsp = {
        on_attach = function(_, bufnr)
          table.insert(attached, bufnr)
        end,
      },
    }

    local buf = open_buf(DOC, "http")
    wait_for_client(buf)
    vim.wait(1000, function()
      return #attached > 0
    end, 10)

    assert.are.same({ buf }, attached)
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: The language server attaches to http, rest, json, yaml and bruno buffers
  for _, filetype in ipairs { "http", "rest", "json", "yaml", "bruno" } do
    -- @scenario specs/behaviours/editor-lsp.feature: The language server attaches to http, rest, json, yaml and bruno buffers
    it("attaches the language server to a " .. filetype .. " buffer with the default lsp.filetypes", function()
      local buf = open_buf(DOC, filetype)

      assert.is_not_nil(wait_for_client(buf))
    end)
  end

  -- @scenario specs/behaviours/editor-lsp.feature: The language server offers completion, hover, symbols and code actions
  it("offers completion items for a request line of an attached http buffer", function()
    local buf = open_buf(DOC, "http")
    wait_for_client(buf)

    local items = ask(buf, "textDocument/completion", position(buf, 1, 4))

    assert.is_true(#(items.items or items) > 0)
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: The language server offers completion, hover, symbols and code actions
  it("offers hover text for the request line of an attached http buffer", function()
    local buf = open_buf(DOC, "http")
    wait_for_client(buf)

    local hover = ask(buf, "textDocument/hover", position(buf, 1, 0))

    assert.is_true(hover.contents.value:find("POST https://example.test/items", 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: The language server offers completion, hover, symbols and code actions
  it("lists the request as a document symbol of an attached http buffer", function()
    local buf = open_buf(DOC, "http")
    wait_for_client(buf)

    local symbols = ask(buf, "textDocument/documentSymbol", { textDocument = { uri = uri_from_buf(buf) } })
    local names = vim.tbl_map(function(symbol)
      return symbol.name
    end, symbols)

    assert.is_true(vim.list_contains(names, "items"))
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: The language server offers completion, hover, symbols and code actions
  it("offers code actions for the request line of an attached http buffer", function()
    local buf = open_buf(DOC, "http")
    wait_for_client(buf)

    local actions = ask(buf, "textDocument/codeAction", position(buf, 1, 0))
    local titles = vim.tbl_map(function(action)
      return action.title
    end, actions or {})

    assert.is_true(vim.list_contains(titles, "Send request"))
    assert.is_true(vim.list_contains(titles, "Copy as cURL"))
  end)

  local BADLY_INDENTED = {
    "POST   https://example.test/items",
    "Content-Type:    text/plain",
    "",
    "plain body",
  }

  -- @scenario specs/behaviours/editor-lsp.feature: LSP formatting rewrites the whole buffer or only the selected range
  it("formats the whole buffer of a badly indented request with the language server", function()
    local buf = open_buf(BADLY_INDENTED, "http")
    wait_for_client(buf)

    local edits = ask(
      buf,
      "textDocument/formatting",
      { textDocument = { uri = uri_from_buf(buf) }, options = { tabSize = 2, insertSpaces = true } }
    )
    vim.lsp.util.apply_text_edits(edits, buf, "utf-16")

    local lines = lines_of(buf)
    assert.is_not_nil(find_line(lines, "POST https://example.test/items HTTP/1.1"))
    assert.is_not_nil(find_line(lines, "Content-Type: text/plain"))
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: LSP formatting rewrites the whole buffer or only the selected range
  it("formats only the selected lines and keeps the request line when the range is the headers", function()
    local buf = open_buf(BADLY_INDENTED, "http")
    wait_for_client(buf)
    local params = position(buf, 2, 0)
    params.range = { start = { line = 1, character = 0 }, ["end"] = { line = 2, character = 0 } }
    params.options = { tabSize = 2, insertSpaces = true }

    local edits = ask(buf, "textDocument/rangeFormatting", params)
    vim.lsp.util.apply_text_edits(edits, buf, "utf-16")

    local lines = lines_of(buf)
    assert.is_not_nil(find_line(lines, "POST   https://example.test/items"))
    assert.is_not_nil(find_line(lines, "Content-Type: text/plain"))
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: lsp.formatter indent sets the indentation of script blocks
  it("indents the script block lines by 4 spaces with the real formatter when lsp.formatter indent is 4", function()
    CONFIG.setup { global_keymaps = false, lsp = { formatter = { indent = 4 } } }
    local buf = open_buf({
      "POST https://example.test/items",
      "Content-Type: text/plain",
      "",
      "plain body",
      "",
      "> {%",
      'client.log("done")',
      "%}",
    }, "http")
    wait_for_client(buf)

    local edits = ask(
      buf,
      "textDocument/formatting",
      { textDocument = { uri = uri_from_buf(buf) }, options = { tabSize = 2, insertSpaces = true } }
    )
    vim.lsp.util.apply_text_edits(edits, buf, "utf-16")

    assert.is_not_nil(find_line(lines_of(buf), "    client.log('done');"))
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: Folding hides the body lines of a request
  it("folds the request line together with the body lines below it", function()
    local buf = open_buf({
      "POST https://example.test/items",
      "Content-Type: application/json",
      "",
      "{",
      '  "a": 1,',
      "}",
    }, "http")
    wait_for_client(buf)

    local ranges = ask(buf, "textDocument/foldingRange", { textDocument = { uri = uri_from_buf(buf) } })
    ---@param range lsp.FoldingRange
    local folded = vim.iter(ranges):find(function(range)
      return range.startLine == 0 and range.endLine >= 5
    end)

    assert.is_not_nil(folded)
  end)

  -- A Bruno request file in the folder of a collection, with one request of the given method and URL.
  local function bru_request(name, method, url, seq)
    return {
      "meta {",
      "  name: " .. name,
      "  type: http",
      "  seq: " .. seq,
      "}",
      "",
      method .. " {",
      "  url: " .. url,
      "  body: none",
      "  auth: none",
      "}",
    }
  end

  -- Writes a collection of two requests in the format of the row, and returns the path that the buffer names.
  local function write_collection(dir, row)
    if row.ft == "bruno" then
      -- the buffer is one request file of the collection folder; the converter reads every request in that folder
      local folder = dir .. "/shop"
      vim.fn.mkdir(folder, "p")
      vim.fn.writefile({ "meta {", "  name: shop", "}" }, folder .. "/collection.bru")
      vim.fn.writefile(bru_request("two", "post", "https://example.test/two", 2), folder .. "/two.bru")
      vim.fn.writefile(bru_request("one", "get", "https://example.test/one", 1), folder .. "/one.bru")
      return folder .. "/one.bru"
    end

    local path = dir .. "/" .. row.name
    vim.fn.writefile(vim.split(row.text, "\n", { plain = true }), path)
    return path
  end

  local COLLECTION_ROWS = {
    {
      format = "JSON collection",
      ft = "json",
      name = "collection.json",
      text = vim.json.encode {
        info = { name = "shop", schema = "https://schema.getpostman.com/json/collection/v2.1.0/collection.json" },
        item = {
          { name = "one", request = { method = "GET", url = { raw = "https://example.test/one" } } },
          { name = "two", request = { method = "POST", url = { raw = "https://example.test/two" } } },
        },
      },
    },
    {
      format = "YAML collection",
      ft = "yaml",
      name = "collection.yaml",
      text = table.concat({
        "openapi: 3.0.0",
        "info:",
        "  title: shop",
        '  version: "1.0"',
        "servers:",
        "  - url: https://example.test",
        "paths:",
        "  /one:",
        "    get:",
        "      responses:",
        '        "200":',
        "          description: ok",
        "  /two:",
        "    post:",
        "      responses:",
        '        "200":',
        "          description: ok",
      }, "\n"),
    },
    { format = "Bruno collection", ft = "bruno" },
  }

  for _, row in ipairs(COLLECTION_ROWS) do
    -- @scenario specs/behaviours/editor-lsp.feature: A code action converts a collection file into http requests
    it("converts the " .. row.format .. " into http requests when the Convert to HTTP action is applied", function()
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      local path = write_collection(dir, row)
      local buf = h.create_buf(vim.fn.readfile(path), path)
      vim.bo[buf].filetype = row.ft
      -- the pinned kulala-fmt of the build runs for real; only its first-use update step is skipped here
      table.insert(
        fmt_doubles,
        stub(FMT, "check_formatter", function()
          return true
        end)
      )
      require("kulala.cmd.lsp").start(buf, row.ft)
      wait_for_client(buf)

      local actions = ask(buf, "textDocument/codeAction", position(buf, 0, 0))
      ---@param action lsp.CodeAction
      local convert = vim.iter(actions or {}):find(function(action)
        return action.title == "Convert to HTTP"
      end)
      assert.is_not_nil(convert)
      convert.fn()

      -- the converter keeps each request's method and path; the YAML collection puts its server in a variable
      local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
      local text = table.concat(lines, "\n")
      assert.is_true(text:find("GET ", 1, true) ~= nil and text:find("/one", 1, true) ~= nil, text)
      assert.is_true(text:find("POST ", 1, true) ~= nil and text:find("/two", 1, true) ~= nil, text)
      vim.fn.delete(dir, "rf")
    end)
  end
end)
