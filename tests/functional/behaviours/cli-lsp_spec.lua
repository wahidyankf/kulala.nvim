-- Integration binding for cli-lsp.feature.
-- The real Kulala language server attaches to real buffers through the Neovim LSP client, and each request goes through
-- that client. The GraphQL schema and the environment file are real files in a scratch directory next to the buffer.
-- Nothing leaves the machine: no curl request is sent by these scenarios.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local LSP = require("kulala.cmd.lsp")
local h = require("test_helper")
local uri_from_buf = require("test_helper.uri").from_buf

local DOC = {
  "# @name items",
  "GET https://example.test/items",
  "Accept: application/json",
}

local SCHEMA = vim.json.encode {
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

local dirs = {} -- scratch directories that the tests made, removed after each test
local snapshot

local function scratch_dir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  table.insert(dirs, dir)
  return dir
end

-- Creates a buffer with the text and the filetype, and makes it the current buffer. A name puts it in a real directory.
local function open_buf(lines, filetype, name)
  -- a named buffer is what the editor sends; a nameless one maps back to another buffer by its URI
  -- a real file of the same name lets the server find the files next to it (it reads the directory of a file on disk)
  if name then vim.fn.writefile(lines or DOC, name) end
  local buf = h.create_buf(lines or DOC, name or (scratch_dir() .. "/requests." .. filetype))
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

-- Puts the cursor on a line (1-based), asks the attached server, and returns the result of its reply.
local function ask(buf, method, line, character, extra)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { line, character or 0 })
  local params = {
    textDocument = { uri = uri_from_buf(buf) },
    position = { line = line - 1, character = character or 0 },
  }
  for key, value in pairs(extra or {}) do
    params[key] = value
  end
  local replies = vim.lsp.buf_request_sync(buf, method, params, 3000) or {}
  local result
  for _, reply in pairs(replies) do
    if reply.result ~= nil then result = reply.result end
  end
  return result
end

local function completion(buf, line, character)
  local result = ask(buf, "textDocument/completion", line, character)
  local items = result and (result.items or result) or {}
  return items
end

local function has_label(items, label)
  ---@param entry lsp.CompletionItem
  return vim.iter(items):any(function(entry)
    return entry.label == label
  end)
end

local function item_named(items, label)
  ---@param entry lsp.CompletionItem
  return vim.iter(items):find(function(entry)
    return entry.label == label
  end)
end

local function titles_of(actions)
  return vim.tbl_map(function(action)
    return action.title
  end, actions or {})
end

local function messages_text()
  return vim.api.nvim_exec2("messages", { output = true }).output
end

local function count_plain(text, needle)
  local count, from = 0, 1
  while true do
    local s, e = text:find(needle, from, true)
    if not s then return count end
    count, from = count + 1, e + 1
  end
end

describe("language server for HTTP files (integration)", function()
  before_each(function()
    snapshot = assert:snapshot()
    h.delete_all_bufs()
    DB.global_data.responses = {}
    CONFIG.setup { global_keymaps = false }
  end)

  after_each(function()
    for _, client in ipairs(vim.lsp.get_clients { name = "kulala" }) do
      client:stop(true)
    end
    snapshot:revert()
    h.delete_all_bufs()
    for _, dir in ipairs(dirs) do
      vim.fn.delete(dir, "rf")
    end
    dirs = {}
    vim.g.kulala_selected_env = nil
    CONFIG.setup { global_keymaps = false }
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: The language server attaches to http, rest, json, yaml and bruno buffers
  for _, filetype in ipairs { "http", "rest", "json", "yaml", "bruno" } do
    -- @scenario specs/behaviours/cli-lsp.feature: The language server attaches to http, rest, json, yaml and bruno buffers
    it("attaches the Kulala language server to a " .. filetype .. " buffer", function()
      local buf = open_buf(DOC, filetype)

      assert.is_not_nil(wait_for_client(buf))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: Export file and export folder actions are offered in http and rest buffers
  for _, filetype in ipairs { "http", "rest" } do
    -- @scenario specs/behaviours/cli-lsp.feature: Export file and export folder actions are offered in http and rest buffers
    it("offers Export file and Export folder in a " .. filetype .. " buffer", function()
      local buf = open_buf(DOC, filetype)
      wait_for_client(buf)

      local titles = titles_of(ask(buf, "textDocument/codeAction", 1, 0))

      assert.is_true(vim.tbl_contains(titles, "Export file"))
      assert.is_true(vim.tbl_contains(titles, "Export folder"))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: The Convert to HTTP action is offered in json, yaml and bruno buffers
  for _, filetype in ipairs { "json", "yaml", "bruno" } do
    -- @scenario specs/behaviours/cli-lsp.feature: The Convert to HTTP action is offered in json, yaml and bruno buffers
    it("offers Convert to HTTP in a " .. filetype .. " buffer", function()
      local buf = open_buf({ "{}" }, filetype)
      wait_for_client(buf)

      local titles = titles_of(ask(buf, "textDocument/codeAction", 1, 0))

      assert.is_true(vim.tbl_contains(titles, "Convert to HTTP"))
    end)
  end

  local METHOD_ROWS = {
    {
      lines = { "" },
      line = 1,
      character = 0,
      check = function(items)
        return has_label(items, "GET")
      end,
    },
    {
      lines = { "GET " },
      line = 1,
      character = 4,
      check = function(items)
        local scheme = item_named(items, "https")
        return scheme ~= nil and scheme.insertText == "https://"
      end,
    },
  }

  for _, row in ipairs(METHOD_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion offers methods on a new line and the scheme after a method
    it("completion offers the methods or the scheme at the cursor of an http buffer", function()
      local buf = open_buf(row.lines, "http")
      wait_for_client(buf)

      assert.is_true(row.check(completion(buf, row.line, row.character)))
    end)
  end

  local HEADER_ROWS = {
    { lines = { "POST https://example.test/items", "" }, line = 2, character = 0, want = "Content-Type" },
    {
      lines = { "POST https://example.test/items", "Content-Type: " },
      line = 2,
      character = #"Content-Type: ",
      want = "application/json",
    },
  }

  for _, row in ipairs(HEADER_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion offers header names and then header values after the colon
    it("completion offers " .. row.want .. " at the cursor of an http buffer", function()
      local buf = open_buf(row.lines, "http")
      wait_for_client(buf)

      assert.is_true(has_label(completion(buf, row.line, row.character), row.want))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: Completion after double braces offers document, environment and request names
  it(
    "completion after double braces offers the document variable, the environment variable and the request name",
    function()
      local dir = scratch_dir()
      vim.fn.writefile({ vim.json.encode { dev = { token = "integration-token" } } }, dir .. "/http-client.env.json")
      vim.g.kulala_selected_env = "dev"
      local buf = open_buf({
        "@baseUrl = https://example.test",
        "",
        "# @name Login",
        "POST https://example.test/login",
        "",
        "###",
        "GET https://example.test/{{",
      }, "http", dir .. "/requests.http")
      wait_for_client(buf)

      local items = completion(buf, 7, #"GET https://example.test/{{")

      local token = item_named(items, "token")
      assert.is_true(has_label(items, "baseUrl"))
      assert.is_true(token ~= nil and token.documentation.value == "integration-token")
      assert.is_true(has_label(items, "Login"))
    end
  )

  -- @scenario specs/behaviours/cli-lsp.feature: Completion after {{$ offers dynamic variables and the auth tokens as snippets
  it("completion after {{$ offers dynamic variables, and the auth token as a snippet", function()
    local buf = open_buf({ "GET https://example.test/items", "", "{{$" }, "http")
    wait_for_client(buf)

    local items = completion(buf, 3, 3)
    local auth = item_named(items, "$auth.token")

    assert.is_true(has_label(items, "$uuid"))
    assert.is_not_nil(auth)
    assert.are.equal(vim.lsp.protocol.InsertTextFormat.Snippet, auth.insertTextFormat)
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: Completion after the metadata marker offers metadata names
  it("completion after the metadata marker offers metadata names", function()
    local buf = open_buf({ "GET https://example.test/items", "# @" }, "http")
    wait_for_client(buf)

    local items = completion(buf, 2, 3)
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
      wait_for_client(buf)

      assert.is_true(has_label(completion(buf, 2, #line), row.want))
    end)
  end

  local SCRIPT_ROWS = {
    {
      text = "an http buffer with a script block",
      lines = { "POST https://example.test/items", "", "> {%", "client.", "%}" },
      filetype = "http",
      line = 4,
    },
    { text = "a JavaScript buffer", lines = { "client." }, filetype = "javascript", line = 1 },
  }

  for _, row in ipairs(SCRIPT_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion inside script blocks and JavaScript buffers offers script API names
    it("completion inside " .. row.text .. " offers the script API names", function()
      local buf = open_buf(row.lines, row.filetype)
      if row.filetype == "javascript" then LSP.start(buf, "javascript") end
      wait_for_client(buf)

      local items = completion(buf, row.line, #"client.")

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
    wait_for_client(buf)

    local items = completion(buf, 7, #"run #")

    assert.is_true(has_label(items, "Login"))
    assert.is_true(has_label(items, "Create user"))
  end)

  local ANGLE_ROWS = {
    { marker = "<", want = "< {% %}", text = "snippets for request scripts" },
    { marker = ">", want = "> {% %}", text = "snippets for response scripts" },
  }

  for _, row in ipairs(ANGLE_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion after angle brackets offers snippets for script and redirect lines
    it("completion after " .. row.marker .. " offers " .. row.text, function()
      local buf = open_buf({ "POST https://example.test/items", "", row.marker }, "http")
      wait_for_client(buf)

      local item = item_named(completion(buf, 3, 1), row.want)

      assert.is_not_nil(item, "offers " .. row.text)
      assert.are.equal(vim.lsp.protocol.InsertTextFormat.Snippet, item.insertTextFormat)
    end)
  end

  local GRAPHQL_ROWS = {
    { text = "inside the query block", line = 6, character = 2, want = "users" },
    { text = "inside the parentheses after users", line = 5, character = #"  users(", want = "limit" },
  }

  for _, row in ipairs(GRAPHQL_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Completion of GraphQL names comes from the schema file next to the buffer
    it("completion of GraphQL names " .. row.text .. " offers " .. row.want, function()
      local dir = scratch_dir()
      vim.fn.writefile({ SCHEMA }, dir .. "/api.example.com.graphql-schema.json")
      local buf = open_buf(GRAPHQL, "http", dir .. "/requests.http")
      wait_for_client(buf)

      assert.is_true(has_label(completion(buf, row.line, row.character), row.want))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: A missing GraphQL schema file is reported with a warning only once
  it("a missing GraphQL schema file is reported with one warning when completion is asked twice", function()
    CONFIG.set { debug = 3 }
    local dir = scratch_dir()
    local schema_path = dir .. "/missing.example.test.graphql-schema.json"
    local buf = open_buf({
      "POST https://missing.example.test/graphql",
      "",
      "query {",
      "  users",
      "}",
    }, "http", dir .. "/requests.http")
    wait_for_client(buf)

    local before = messages_text()
    completion(buf, 4, #"  users")
    completion(buf, 4, #"  users")

    local added = messages_text():sub(#before + 1)
    assert.are.equal(
      1,
      count_plain(added, "Cannot find " .. schema_path .. ". LSP GraphQL features will not be available.")
    )
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: Hover over a request shows the same details as the inspect command
  it("hover over a request shows the same details that the inspect command shows", function()
    local buf = open_buf(DOC, "http")
    wait_for_client(buf)

    local hover = ask(buf, "textDocument/hover", 2, 0)
    require("kulala").inspect()
    local inspect_buf = vim.fn.bufnr("kulala://inspect")
    local inspected = vim.api.nvim_buf_get_lines(inspect_buf, 0, -1, false)

    assert.is_true(inspect_buf > 0)
    assert.are.equal(table.concat(inspected, "\n"), hover.contents.value)
    vim.api.nvim_buf_delete(inspect_buf, { force = true })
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
    wait_for_client(buf)

    local symbols = ask(buf, "textDocument/documentSymbol", 1, 0)
    ---@param symbol lsp.DocumentSymbol
    local request = vim.iter(symbols or {}):find(function(symbol)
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
    wait_for_client(buf)

    local ranges = ask(buf, "textDocument/foldingRange", 1, 0) or {}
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
    { action = "the whole document is formatted", range = nil, formatted = 2, unformatted = 0 },
    {
      action = "only the lines of the first request are formatted as a range",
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

  local function count_line(lines, text)
    return #vim.tbl_filter(function(line)
      return line == text
    end, lines)
  end

  for _, row in ipairs(FORMAT_ROWS) do
    -- @scenario specs/behaviours/cli-lsp.feature: Formatting covers the whole document or a range when the formatter is enabled
    it("formatting " .. row.action .. " when the formatter is enabled", function()
      CONFIG.set { lsp = { formatter = { indent = 2 } } }
      local buf = open_buf(UNFORMATTED, "http")
      wait_for_client(buf)
      local extra
      local method = "textDocument/formatting"
      if row.range then
        method = "textDocument/rangeFormatting"
        extra = {
          range = {
            start = { line = row.range[1] - 1, character = 0 },
            ["end"] = { line = row.range[2], character = 0 },
          },
        }
      end

      local edits = ask(buf, method, 2, 0, extra)
      vim.lsp.util.apply_text_edits(edits, buf, "utf-16")

      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      assert.are.equal(row.formatted, count_line(lines, "Content-Type: text/plain"))
      assert.are.equal(row.unformatted, count_line(lines, "Content-Type:text/plain"))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: Code actions offer the 14 Kulala commands in http and rest buffers
  for _, filetype in ipairs { "http", "rest" } do
    -- @scenario specs/behaviours/cli-lsp.feature: Code actions offer the 14 Kulala commands in http and rest buffers
    it("code actions offer exactly 14 Kulala commands in a " .. filetype .. " buffer", function()
      local buf = open_buf(DOC, filetype)
      wait_for_client(buf)

      local actions = ask(buf, "textDocument/codeAction", 2, 0) or {}
      local titles = titles_of(actions)

      assert.are.equal(14, #actions)
      assert.is_true(vim.tbl_contains(titles, "Copy as cURL"))
      assert.is_true(vim.tbl_contains(titles, "Send request"))
      assert.is_true(vim.tbl_contains(titles, "Export folder"))
    end)
  end

  -- @scenario specs/behaviours/cli-lsp.feature: A language server failure prints Errors in Kulala LSP and offers a bug report
  it("a failing request prints Errors in Kulala LSP and asks for a bug report", function()
    CONFIG.set { debug = 3 }
    local prompts = {}
    stub(vim.fn, "confirm", function(prompt)
      table.insert(prompts, prompt)
      return 2
    end)
    local buf = open_buf(DOC, "http")
    wait_for_client(buf)

    -- a completion request without parameters makes the handler fail, as a broken request would
    vim.lsp.buf_request_sync(buf, "textDocument/completion", {}, 3000)
    vim.wait(2000, function()
      return #prompts > 0
    end, 10)

    assert.is_true(messages_text():find("Errors in Kulala LSP:", 1, true) ~= nil)
    assert.is_true(vim.tbl_contains(prompts, "This looks like a bug. Would you like to generate a bug report?"))
  end)

  -- @scenario specs/behaviours/cli-lsp.feature: A language server that stops prints its exit code
  it("a language server that is told to exit prints its exit code", function()
    CONFIG.set { debug = 3 }
    local buf = open_buf(DOC, "http")
    local client = wait_for_client(buf)

    client:notify("exit", {})
    vim.wait(3000, function()
      return messages_text():find("Server exited with code", 1, true) ~= nil
    end, 10)

    assert.is_true(messages_text():find("Server exited with code 0", 1, true) ~= nil)
  end)
end)
