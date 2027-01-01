-- Unit binding for cli-lsp.feature.
-- Hermetic: the language server is the in-process server of kulala.cmd.lsp. vim.lsp.start is a double that records the
-- config and the dispatchers the server would get, so a test asks the server directly. Buffers, windows, the tree-sitter
-- parse, completion, the outline, folding and the inspect float are real editor state. The file system, the process
-- runner, prompts and messages are the doubles of unit.behaviours.doubles (or one stub of a prompt).
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local LSP = require("kulala.cmd.lsp")
local uri_from_buf = require("test_helper.uri").from_buf

local real_get_parser = vim.treesitter.get_parser
local KIND = vim.lsp.protocol.CompletionItemKind
local FORMAT = vim.lsp.protocol.InsertTextFormat

-- The tree-sitter parser loads its injection queries from files. Every parser the tests create gets empty injections,
-- and the grammars are loaded here, before the hermetic helper is active.
local NO_INJECTIONS = {}
for _, lang in ipairs { "comment", "graphql", "javascript", "json", "kulala_http", "lua", "xml" } do
  pcall(vim.treesitter.language.add, lang)
  NO_INJECTIONS[lang] = ""
end

local PROMPT = "This looks like a bug. Would you like to generate a bug report?"
local DOC = {
  "# @name items",
  "GET https://example.test/items",
  "Accept: application/json",
}

local starts = {} -- { config, dispatchers } for each start that vim.lsp.start was asked to make

local function open_buf(lines, ft, name)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_set_current_buf(buf)
  vim.cmd("noautocmd file " .. (name or ("/unit/cli-lsp-" .. buf .. ".http")))
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines or {})
  vim.bo[buf].filetype = ft or "http"
  DB.set_current_buffer(buf)
  return buf
end

-- The cursor and the text document of a request, as the editor sends them (line is 1-based, character is 0-based).
local function at(buf, line, character)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { line, character or 0 })
  return {
    textDocument = { uri = uri_from_buf(buf) },
    position = { line = line - 1, character = character or 0 },
  }
end

local function start_for(buf)
  ---@param entry kulala.test.ServerStart
  return vim.iter(starts):find(function(entry)
    return entry.config.bufnr == buf
  end)
end

local function started_for(buf)
  ---@param entry kulala.test.ServerStart
  return vim.iter(starts):any(function(entry)
    return entry.config.bufnr == buf and entry.config.name == "kulala"
  end)
end

-- Asks the in-process server of the buffer, and returns the result it hands back to the client.
local function ask(buf, method, params)
  local entry = start_for(buf)
  local reply = {}
  entry.config.cmd(entry.dispatchers).request(method, params, function(err, result)
    reply.err, reply.result = err, result
  end)
  return reply.result, reply.err
end

-- The completion items that the server offers at a position of the buffer.
local function complete(buf, line, character)
  return ask(buf, "textDocument/completion", at(buf, line, character)).items
end

local function has_label(items, label)
  ---@param item lsp.CompletionItem
  return vim.iter(items):any(function(item)
    return item.label == label
  end)
end

local function item_named(items, label)
  ---@param item lsp.CompletionItem
  return vim.iter(items):find(function(item)
    return item.label == label
  end)
end

local function count_of(lines, text)
  return #vim.tbl_filter(function(line)
    return line == text
  end, lines)
end

local function titles_of(actions)
  return vim.tbl_map(function(action)
    return action.title
  end, actions)
end

local function messages_include(text)
  return vim.iter(D.messages):any(function(message)
    return tostring(message):find(text, 1, true) ~= nil
  end)
end

local function setup_config(opts)
  stub(vim.fn, "stdpath", function(kind)
    return "/unit/" .. kind
  end)
  stub(vim.uv, "fs_stat", function()
    return nil
  end)
  CONFIG.setup(opts)
end

describe("Kulala language server", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    starts = {}
    stub(vim.lsp, "start", function(config)
      -- the real client gives the server the on_exit of its config as the dispatcher
      table.insert(starts, { config = config, dispatchers = { on_exit = config.on_exit } })
      return #starts
    end)
    vim.treesitter.language.register("kulala_http", { "http", "rest" })
    stub(vim.treesitter, "get_parser", function(bufnr, lang, opts)
      return real_get_parser(bufnr, lang, vim.tbl_extend("force", opts or {}, { injections = NO_INJECTIONS }))
    end)
    CONFIG.set { debug = 3 }
    CONFIG.get().initialized = true
  end)

  after_each(function()
    local inspect_buf = vim.fn.bufnr("kulala://inspect")
    if inspect_buf > 0 then pcall(vim.api.nvim_buf_delete, inspect_buf, { force = true }) end
    vim.api.nvim_create_augroup("Kulala filetype setup", { clear = true })
    snapshot:revert()
    D.reset()
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: Export file and export folder actions are offered in http and rest buffers
  for _, filetype in ipairs { "http", "rest" } do
    -- @scenario specs/behaviours/cli-lsp.feature: Export file and export folder actions are offered in http and rest buffers
    it("offers Export file and Export folder in a " .. filetype .. " buffer", function()
      local buf = open_buf(DOC, filetype)
      LSP.start(buf, filetype)

      local titles = titles_of(ask(buf, "textDocument/codeAction", at(buf, 2, 0)))

      assert.is_true(vim.tbl_contains(titles, "Export file"))
      assert.is_true(vim.tbl_contains(titles, "Export folder"))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: The Convert to HTTP action is offered in json, yaml and bruno buffers
  for _, filetype in ipairs { "json", "yaml", "bruno" } do
    -- @scenario specs/behaviours/cli-lsp.feature: The Convert to HTTP action is offered in json, yaml and bruno buffers
    it("offers Convert to HTTP in a " .. filetype .. " buffer", function()
      local buf = open_buf({ "{}" }, filetype)
      LSP.start(buf, filetype)

      local titles = titles_of(ask(buf, "textDocument/codeAction", at(buf, 1, 0)))

      assert.is_true(vim.tbl_contains(titles, "Convert to HTTP"))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: The language server attaches to http, rest, json, yaml and bruno buffers
  for _, filetype in ipairs { "http", "rest", "json", "yaml", "bruno" } do
    -- @scenario specs/behaviours/cli-lsp.feature: The language server attaches to http, rest, json, yaml and bruno buffers
    it("attaches the Kulala language server to a " .. filetype .. " buffer by default", function()
      setup_config { global_keymaps = false }

      local buf = open_buf({ "GET https://example.test/items" }, filetype)

      assert.is_true(started_for(buf))
    end)
  end

  local METHOD_ROWS = {
    {
      lines = { "" },
      line = 1,
      character = 0,
      text = "methods such as GET",
      check = function(items)
        return has_label(items, "GET")
      end,
    },
    {
      lines = { "GET " },
      line = 1,
      character = 4,
      text = "the scheme https://",
      check = function(items)
        local scheme = item_named(items, "https")
        return scheme ~= nil and scheme.insertText == "https://"
      end,
    },
  }

  for _, row in ipairs(METHOD_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion offers methods on a new line and the scheme after a method
    it("completion offers " .. row.text, function()
      local buf = open_buf(row.lines, "http")
      LSP.start(buf, "http")

      assert.is_true(row.check(complete(buf, row.line, row.character)), "offers " .. row.text)
    end)
  end

  local HEADER_ROWS = {
    {
      lines = { "POST https://example.test/items", "" },
      line = 2,
      character = 0,
      text = "the header name Content-Type",
      want = "Content-Type",
    },
    {
      lines = { "POST https://example.test/items", "Content-Type: " },
      line = 2,
      character = #"Content-Type: ",
      text = "the value application/json",
      want = "application/json",
    },
  }

  for _, row in ipairs(HEADER_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion offers header names and then header values after the colon
    it("completion offers " .. row.text, function()
      local buf = open_buf(row.lines, "http")
      LSP.start(buf, "http")

      assert.is_true(has_label(complete(buf, row.line, row.character), row.want), "offers " .. row.text)
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: Completion after double braces offers document, environment and request names
  it(
    "completion after double braces offers the document variable, the environment variable and the request name",
    function()
      D.files["/ws/http/http-client.env.json"] = vim.json.encode { dev = { token = "unit-token" } }
      vim.g.kulala_selected_env = "dev"
      local buf = open_buf({
        "@baseUrl = https://example.test",
        "",
        "# @name Login",
        "POST https://example.test/login",
        "",
        "###",
        "GET https://example.test/{{",
      }, "http")
      LSP.start(buf, "http")

      local items = complete(buf, 7, #"GET https://example.test/{{")

      assert.is_true(has_label(items, "baseUrl"))
      assert.is_true(has_label(items, "token"))
      assert.is_true(has_label(items, "Login"))
    end
  )

  -- @scenario specs/behaviours/cli-lsp.feature: Completion after {{$ offers dynamic variables and the auth tokens as snippets
  it("completion after {{$ offers dynamic variables, and the auth token as a snippet", function()
    local buf = open_buf({ "GET https://example.test/items", "", "{{$" }, "http")
    LSP.start(buf, "http")

    local items = complete(buf, 3, 3)
    local auth = item_named(items, "$auth.token")

    assert.is_true(has_label(items, "$uuid"))
    assert.is_not_nil(auth)
    assert.are.equal(KIND.Snippet, auth.kind)
    assert.are.equal(FORMAT.Snippet, auth.insertTextFormat)
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: Completion after the metadata marker offers metadata names
  it("completion after the metadata marker offers metadata names", function()
    local buf = open_buf({ "GET https://example.test/items", "# @" }, "http")
    LSP.start(buf, "http")

    local items = complete(buf, 2, 3)
    local name_item = item_named(items, "name")

    assert.is_not_nil(name_item, "offers the name metadata")
    assert.are.equal("Request name, for the UI and `run #`", name_item.documentation.value)
    assert.is_true(has_label(items, "prompt"), "offers the prompt metadata")
  end)

  local FLAG_ROWS = {
    { marker = "@curl-", want = "curl-location" },
    { marker = "@grpc-", want = "grpc-import-path" },
  }

  for _, row in ipairs(FLAG_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion after @curl- and @grpc- offers the flags of that tool
    it("completion after " .. row.marker .. " offers the flags of that tool", function()
      local line = "# " .. row.marker
      local buf = open_buf({ "GET https://example.test/items", line }, "http")
      LSP.start(buf, "http")

      assert.is_true(has_label(complete(buf, 2, #line), row.want))
    end)
  end

  local SCRIPT_ROWS = {
    {
      text = "an http buffer with a script block",
      ft = "http",
      lines = { "POST https://example.test/items", "", "> {%", "client.", "%}" },
      line = 4,
      character = #"client.",
    },
    { text = "a JavaScript buffer", ft = "javascript", lines = { "client." }, line = 1, character = #"client." },
  }

  for _, row in ipairs(SCRIPT_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion inside script blocks and JavaScript buffers offers script API names
    it("completion inside " .. row.text .. " offers the script API names", function()
      local buf = open_buf(row.lines, row.ft, row.ft == "javascript" and "/unit/cli-lsp-script.js" or nil)
      LSP.start(buf, row.ft)

      local items = complete(buf, row.line, row.character)

      assert.is_true(has_label(items, "client.log"))
      assert.is_true(has_label(items, "response.body"))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: Completion after run # offers the request names of the file
  it("completion after run # offers the request names of the file", function()
    local buf = open_buf({
      "# @name Login",
      "POST https://example.test/login",
      "###",
      "# @name Create user",
      "POST https://example.test/users",
      "###",
      "run #",
    }, "http")
    LSP.start(buf, "http")

    local items = complete(buf, 7, #"run #")

    assert.is_true(has_label(items, "Login"))
    assert.is_true(has_label(items, "Create user"))
  end)

  local ANGLE_ROWS = {
    { marker = "<", text = "snippets for request scripts", want = "< {% %}" },
    { marker = ">", text = "snippets for response scripts", want = "> {% %}" },
  }

  for _, row in ipairs(ANGLE_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion after angle brackets offers snippets for script and redirect lines
    it("completion after " .. row.marker .. " offers " .. row.text, function()
      local buf = open_buf({ "POST https://example.test/items", "", row.marker }, "http")
      LSP.start(buf, "http")

      local item = item_named(complete(buf, 3, 1), row.want)

      assert.is_not_nil(item, "offers " .. row.text)
      assert.are.equal(KIND.Snippet, item.kind)
      assert.are.equal(FORMAT.Snippet, item.insertTextFormat)
    end)
  end

  local SCHEMA = {
    data = {
      __schema = {
        queryType = { name = "Query" },
        types = {
          {
            kind = "OBJECT",
            name = "Query",
            fields = {
              {
                name = "users",
                type = { kind = "OBJECT", name = "User" },
                args = { { name = "limit", type = { kind = "SCALAR", name = "Int" } } },
              },
            },
          },
        },
      },
    },
  }
  local GRAPHQL = {
    "POST https://api.example.com/graphql",
    "Content-Type: application/graphql",
    "",
    "query {",
    "  users( ",
    "  ",
    "}",
  }
  local GRAPHQL_ROWS = {
    { text = "inside the query block", line = 6, character = 2, want = "users" },
    { text = "inside the parentheses after users", line = 5, character = #"  users(", want = "limit" },
  }

  for _, row in ipairs(GRAPHQL_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion of GraphQL names comes from the schema file next to the buffer
    it("completion of GraphQL names " .. row.text .. " offers " .. row.want, function()
      D.files["/ws/http/api.example.com.graphql-schema.json"] = vim.json.encode(SCHEMA)
      local buf = open_buf(GRAPHQL, "http")
      LSP.start(buf, "http")

      assert.is_true(has_label(complete(buf, row.line, row.character), row.want))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: A missing GraphQL schema file is reported with a warning only once
  it("reports a missing GraphQL schema file with one warning when completion is asked twice", function()
    local buf = open_buf({ "POST https://missing.example.test/graphql", "", "query {", "  users", "}" }, "http")
    LSP.start(buf, "http")

    complete(buf, 4, #"  users")
    complete(buf, 4, #"  users")

    local warnings = vim
      .iter(D.messages)
      :filter(function(message)
        return tostring(message):find("Cannot find", 1, true) ~= nil
      end)
      :totable()
    local suffix = "LSP GraphQL features will not be available."
    assert.are.equal(1, #warnings)
    assert.is_true(tostring(warnings[1]):find("/ws/http/missing.example.test.graphql-schema.json", 1, true) ~= nil)
    assert.are.equal(suffix, tostring(warnings[1]):sub(-#suffix))
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: Hover over a request shows the same details as the inspect command
  it("hover over a request shows the same details that the inspect command shows", function()
    local buf = open_buf(DOC, "http")
    LSP.start(buf, "http")

    local hover = ask(buf, "textDocument/hover", at(buf, 2, 0))
    require("kulala").inspect()
    local inspect_buf = vim.fn.bufnr("kulala://inspect")
    local inspected = vim.api.nvim_buf_get_lines(inspect_buf, 0, -1, false)

    assert.is_true(inspect_buf > 0)
    assert.are.equal(table.concat(inspected, "\n"), hover.contents.value)
    assert.is_true(hover.contents.value:find("GET https://example.test/items", 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: The outline lists each request with its metadata, method, URL, headers and body
  it("the outline lists the request with children for its metadata, method, URL, headers and body", function()
    local buf = open_buf({
      "# @name Get users",
      "GET https://api.example.com/users",
      "Accept: application/json",
      "",
      '{"a": 1}',
    }, "http")
    LSP.start(buf, "http")

    local symbols = ask(buf, "textDocument/documentSymbol", { textDocument = { uri = uri_from_buf(buf) } })
    ---@param symbol lsp.DocumentSymbol
    local request = vim.iter(symbols):find(function(symbol)
      return symbol.name == "Get users"
    end)
    local children = vim.tbl_map(function(child)
      return child.name
    end, request and request.children or {})

    assert.is_not_nil(request)
    assert.is_true(vim.tbl_contains(children, "name Get users"))
    assert.is_true(vim.tbl_contains(children, "GET"))
    assert.is_true(vim.tbl_contains(children, "https://api.example.com/users"))
    assert.is_true(vim.tbl_contains(children, "Accept:application/json"))
    ---@param name string
    assert.is_true(vim.iter(children):any(function(name)
      return name:sub(1, 1) == "{"
    end))
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: Folding covers each request block and each comment block
  it("folding covers the comment block and the request block", function()
    local buf = open_buf({
      "# first comment line",
      "# second comment line",
      "###",
      "POST https://example.test/items",
      "Content-Type: text/plain",
      "",
      "plain body",
    }, "http")
    LSP.start(buf, "http")

    local ranges = ask(buf, "textDocument/foldingRange", { textDocument = { uri = uri_from_buf(buf) } })
    ---@param range lsp.FoldingRange
    local comment = vim.iter(ranges):find(function(range)
      return range.kind == "comment" and range.startLine == 0
    end)
    ---@param range lsp.FoldingRange
    local request = vim.iter(ranges):find(function(range)
      return range.kind == "region" and range.startLine == 3
    end)

    assert.is_not_nil(comment)
    assert.is_not_nil(request)
  end)

  local FORMAT_ROWS = {
    {
      action = "the whole document is formatted",
      method = "textDocument/formatting",
      range = nil,
      formatted = 2,
      unformatted = 0,
    },
    {
      action = "only the lines of the first request are formatted as a range",
      method = "textDocument/rangeFormatting",
      range = { 1, 5 },
      formatted = 1,
      unformatted = 1,
    },
  }
  local UNFORMATTED = {
    "POST https://example.test/first",
    "Content-Type:text/plain",
    "",
    "plain body one",
    "",
    "###",
    "POST https://example.test/second",
    "Content-Type:text/plain",
    "",
    "plain body two",
  }

  for _, row in ipairs(FORMAT_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Formatting covers the whole document or a range when the formatter is enabled
    it("formatting " .. row.action .. " when the formatter is enabled", function()
      CONFIG.set { lsp = { formatter = { indent = 2 } } }
      local buf = open_buf(UNFORMATTED, "http")
      LSP.start(buf, "http")
      local params = at(buf, 2)
      if row.range then
        params.range = {
          start = { line = row.range[1] - 1, character = 0 },
          ["end"] = { line = row.range[2], character = 0 },
        }
      end

      local edits = ask(buf, row.method, params)
      vim.lsp.util.apply_text_edits(edits, buf, "utf-16")

      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      assert.are.equal(row.formatted, count_of(lines, "Content-Type: text/plain"))
      assert.are.equal(row.unformatted, count_of(lines, "Content-Type:text/plain"))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: Code actions offer the 14 Kulala commands in http and rest buffers
  for _, filetype in ipairs { "http", "rest" } do
    -- @scenario specs/behaviours/cli-lsp.feature: Code actions offer the 14 Kulala commands in http and rest buffers
    it("code actions offer exactly 14 Kulala commands in a " .. filetype .. " buffer", function()
      local buf = open_buf(DOC, filetype)
      LSP.start(buf, filetype)

      local actions = ask(buf, "textDocument/codeAction", at(buf, 2, 0))
      local titles = titles_of(actions)

      assert.are.equal(14, #actions)
      assert.is_true(vim.tbl_contains(titles, "Copy as cURL"))
      assert.is_true(vim.tbl_contains(titles, "Send request"))
      assert.is_true(vim.tbl_contains(titles, "Export folder"))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: A language server failure prints Errors in Kulala LSP and offers a bug report
  it("a failing request prints Errors in Kulala LSP with the error and asks for a bug report", function()
    local prompts = {}
    stub(vim.fn, "confirm", function(prompt)
      table.insert(prompts, prompt)
      return 2
    end)
    local buf = open_buf(DOC, "http")
    LSP.start(buf, "http")
    local entry = start_for(buf)

    -- a completion request without parameters makes the handler fail, as a broken request would
    entry.config.cmd(entry.dispatchers).request("textDocument/completion", nil, function() end)
    vim.wait(1000, function()
      return #prompts > 0
    end, 5)

    assert.is_true(messages_include("Errors in Kulala LSP:"))
    assert.is_true(messages_include("attempt to index"))
    assert.is_true(vim.tbl_contains(prompts, PROMPT))
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: A language server that stops prints its exit code
  it("a language server that is told to exit prints its exit code", function()
    local buf = open_buf(DOC, "http")
    LSP.start(buf, "http")
    local entry = start_for(buf)

    entry.config.cmd(entry.dispatchers).notify("exit", {})

    assert.is_true(messages_include("Server exited with code 0"))
  end)
end)
