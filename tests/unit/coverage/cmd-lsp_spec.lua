-- Plain unit spec for kulala.cmd.lsp (coverage batch c): the in-process language server, asked directly through the
-- server that vim.lsp.start receives. Buffers, windows and the tree-sitter parse are the editor's; the file system,
-- the environment and the auth configs are doubles.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Kulala = require("kulala")
local LSP = require("kulala.cmd.lsp")
local Oauth = require("kulala.ui.auth_manager")
local Ui = require("kulala.ui")
local uri_from_buf = require("test_helper.uri").from_buf

local real_get_parser = vim.treesitter.get_parser

-- The tree-sitter parser loads its injection queries from files. Every parser the tests create gets empty injections,
-- and the grammars are loaded here, before the hermetic helper is active.
local NO_INJECTIONS = {}
for _, lang in ipairs { "comment", "graphql", "javascript", "json", "kulala_http", "lua", "xml" } do
  pcall(vim.treesitter.language.add, lang)
  NO_INJECTIONS[lang] = ""
end

local starts = {} -- { config, dispatchers } for each start that vim.lsp.start was asked to make

local function open_buf(lines, ft)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_set_current_buf(buf)
  vim.cmd("noautocmd file /unit/lsp-" .. buf .. ".http")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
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

-- The module keeps its handler table and its source builder local. The tests reach them through the upvalues of the
-- server function that vim.lsp.start receives, because no public path builds a source with global options.
local function upvalue_named(fn, name)
  for i = 1, 1000 do
    local found, value = debug.getupvalue(fn, i)
    if not found then return nil end
    if found == name then return value end
  end
end

local function start_for(buf)
  ---@param entry kulala.test.ServerStart
  return vim.iter(starts):find(function(entry)
    return entry.config.bufnr == buf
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

local function complete(buf, line, character)
  return ask(buf, "textDocument/completion", at(buf, line, character)).items
end

local function item_named(items, label)
  ---@param item lsp.CompletionItem
  return vim.iter(items):find(function(item)
    return item.label == label
  end)
end

describe("Kulala language server internals", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    starts = {}
    stub(vim.lsp, "start", function(config)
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
    vim.api.nvim_create_augroup("Kulala filetype setup", { clear = true })
    snapshot:revert()
    D.reset()
  end)

  it("reads the environment again for a request in another buffer", function()
    vim.g.kulala_selected_env = "dev"
    D.files["/ws/http/http-client.env.json"] = vim.json.encode { dev = { host = "first.example.test" } }
    local first = open_buf({ "GET https://{{host}}/a" }, "http")
    LSP.start(first, "http")
    complete(first, 1, 14)

    D.files["/ws/http/http-client.env.json"] = vim.json.encode { dev = { host = "second.example.test" } }
    local second = open_buf({ "GET https://{{host}}/b" }, "http")
    LSP.start(second, "http")
    local items = complete(second, 1, 14)

    assert.is_same("second.example.test", item_named(items, "host").documentation.value)
  end)

  it("offers the auth configs inside an $auth.token argument", function()
    stub(Oauth, "get_env", function()
      return { github = { auth_data = { access_token = "t" } } }
    end)
    local line = 'Authorization: Bearer {{$auth.token("gi'
    local buf = open_buf({ "GET https://auth.example.test/items", line }, "http")
    LSP.start(buf, "http")

    local item = item_named(complete(buf, 2, #line), "github")

    assert.is_not_nil(item)
    assert.are.equal("Auth Config", item.labelDetails.description)
  end)

  it("describes a wrapped GraphQL field type with the type it wraps", function()
    D.files["/ws/http/ofType.example.test.graphql-schema.json"] = vim.json.encode {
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
                  type = { kind = "NON_NULL", ofType = { kind = "OBJECT", name = "User" } },
                },
              },
            },
          },
        },
      },
    }
    local buf = open_buf({ "POST https://ofType.example.test/graphql", "", "query {", "  users", "}" }, "http")
    LSP.start(buf, "http")

    local item = item_named(complete(buf, 4, #"  users"), "users")

    assert.is_not_nil(item)
    assert.truthy(item.documentation.value:find("NON_NULL", 1, true))
    assert.truthy(item.documentation.value:find("name:` [User]", 1, true))
  end)

  it("reads the schema of a URL whose host is an environment variable", function()
    D.os_env = { GQL_HOST = "env.example.test" }
    D.files["/ws/http/env.example.test.graphql-schema.json"] = vim.json.encode {
      data = {
        __schema = {
          queryType = { name = "Query" },
          types = {
            {
              kind = "OBJECT",
              name = "Query",
              fields = { { name = "users", type = { kind = "SCALAR", name = "ID" } } },
            },
          },
        },
      },
    }
    local buf = open_buf({ "POST https://{{GQL_HOST}}/graphql", "", "query {", "  users", "}" }, "http")
    LSP.start(buf, "http")

    assert.is_not_nil(item_named(complete(buf, 4, #"  users"), "users"))
  end)

  it("offers the fields of the object that a wrapped GraphQL field returns", function()
    D.files["/ws/http/wrapped.example.test.graphql-schema.json"] = vim.json.encode {
      data = {
        __schema = {
          queryType = { name = "Query" },
          types = {
            {
              kind = "OBJECT",
              name = "Query",
              fields = {
                { name = "users", type = { kind = "NON_NULL", ofType = { kind = "OBJECT", name = "User" } } },
              },
            },
            { kind = "OBJECT", name = "User", fields = { { name = "id", type = { kind = "SCALAR", name = "ID" } } } },
          },
        },
      },
    }
    local buf =
      open_buf({ "POST https://wrapped.example.test/graphql", "", "query {", "  users {", "    ", "  }", "}" }, "http")
    LSP.start(buf, "http")

    assert.is_not_nil(item_named(complete(buf, 5, 4), "id"))
  end)

  it("offers the schema types when the block above the cursor names no schema type", function()
    D.files["/ws/http/nested.example.test.graphql-schema.json"] = vim.json.encode {
      data = {
        __schema = {
          queryType = { name = "Query" },
          types = {
            {
              kind = "OBJECT",
              name = "Query",
              fields = {
                { name = "users", type = { kind = "NON_NULL", ofType = { kind = "OBJECT", name = "User" } } },
              },
            },
            { kind = "OBJECT", name = "User", fields = { { name = "id", type = { kind = "SCALAR", name = "ID" } } } },
          },
        },
      },
    }
    local buf =
      open_buf({ "POST https://nested.example.test/graphql", "", "query {", "  tags {", "    ", "  }", "}" }, "http")
    LSP.start(buf, "http")

    assert.is_not_nil(item_named(complete(buf, 5, 4), "User"))
  end)

  it("runs the environment, clear-globals and send-all commands of the code actions", function()
    local calls = {}
    stub(Kulala, "set_selected_env", function()
      table.insert(calls, "select_environment")
    end)
    stub(Kulala, "scripts_clear_global", function()
      table.insert(calls, "clear_globals")
    end)
    stub(Ui, "open_all", function()
      table.insert(calls, "send_all")
    end)
    local buf = open_buf({ "GET https://example.test/items" }, "http")
    LSP.start(buf, "http")

    local commands = start_for(buf).config.commands
    commands.select_environment()
    commands.clear_globals()
    commands.run_request_all()

    assert.same({ "select_environment", "clear_globals", "send_all" }, calls)
  end)

  it("lists the pre-request and post-request scripts of a request in the outline", function()
    local buf = open_buf({
      "# @name items",
      "< {%",
      'client.log("before")',
      "%}",
      "GET https://example.test/items",
      "",
      "> {%",
      'client.log("after")',
      "%}",
    }, "http")
    LSP.start(buf, "http")

    local symbols = ask(buf, "textDocument/documentSymbol", { textDocument = { uri = uri_from_buf(buf) } })
    ---@param symbol lsp.DocumentSymbol
    local request = vim.iter(symbols):find(function(symbol)
      return symbol.name == "items"
    end)
    local children = vim.tbl_map(function(child)
      return child.name
    end, request.children)

    assert.truthy(vim.tbl_contains(children, "|< Pre-request script"))
    assert.truthy(vim.tbl_contains(children, "|< Post-request script"))
  end)

  it("folds a region under a foldtext that names its first line and its size", function()
    open_buf({ "GET https://example.test/a", "Accept: x", "Accept: y", "###" }, "http")
    local win = vim.api.nvim_get_current_win()
    local saved_method = vim.wo[win].foldmethod
    vim.wo[win].foldmethod = "manual"

    LSP.foldtext()
    vim.cmd("1,3fold")

    assert.equal("▶ GET https://example.test/a [3 lines]", vim.fn.foldtextresult(1))
    vim.wo[win].foldmethod = saved_method
  end)

  it("gives a JavaScript buffer only completion, and an HTTP buffer the outline and actions too", function()
    local js = open_buf({ "client.log(1)" }, "javascript")
    LSP.start(js, "javascript")
    local http = open_buf({ "GET https://example.test/items" }, "http")
    LSP.start(http, "http")

    local js_caps = ask(js, "initialize", { rootPath = "/javascript" }).capabilities
    local http_caps = ask(http, "initialize", { rootPath = "/http" }).capabilities

    assert.is_not_nil(js_caps.completionProvider)
    assert.is_nil(js_caps.codeActionProvider)
    assert.is_true(http_caps.codeActionProvider)
    assert.is_true(http_caps.documentSymbolProvider)
  end)

  it("marks the server as closing when it is terminated", function()
    local buf = open_buf({ "GET https://example.test/items" }, "http")
    LSP.start(buf, "http")
    local entry = start_for(buf)
    local server = entry.config.cmd(entry.dispatchers)

    assert.is_false(server.is_closing())
    server.terminate()
    assert.is_true(server.is_closing())
  end)

  it("answers a request whose handler fails with an internal error, so the client does not wait", function()
    local Inspect = require("kulala.parser.inspect")
    stub(Inspect, "get_contents", function()
      error("hover failed")
    end)
    stub(require("kulala.logger"), "error")
    local buf = open_buf({ "GET https://example.test/items" }, "http")
    LSP.start(buf, "http")

    local result, err = ask(buf, "textDocument/hover", at(buf, 1))

    assert.is_nil(result)
    assert.are.equal(-32603, err.code)
    assert.is_not_nil(err.message:find("hover failed", 1, true))
  end)
  it("adds one global variant after each item of a source that has global options", function()
    local buf = open_buf({ "GET https://example.test/items", "# @curl-" }, "http")
    LSP.start(buf, "http")
    local handlers = assert(upvalue_named(start_for(buf).config.cmd, "handlers"))
    local generic_source = assert(upvalue_named(handlers["textDocument/completion"], "generic_source"))

    local items = generic_source { { { "curl-insecure", "curl-insecure", "Skip checks" } }, "Curl", true }

    local labels = vim.tbl_map(
      ---@param item lsp.CompletionItem
      function(item)
        return item.label
      end,
      items
    )
    assert.are.same({ "curl-insecure", "curl-global-insecure" }, labels)
  end)
end)
