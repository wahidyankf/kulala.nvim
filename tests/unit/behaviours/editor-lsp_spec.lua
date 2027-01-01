-- Unit binding for editor-lsp.feature.
-- Hermetic: the language server is the in-process server of kulala.cmd.lsp. vim.lsp.start is a double that records the
-- client it would start and returns the server's own config, so a test asks the server directly. Buffers, windows, the
-- tree-sitter parse and the formatter run as they do in the editor. The converter process of the code action is a double.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local FMT = require("kulala.formatter.fmt")
local LSP = require("kulala.cmd.lsp")
local SHELL = require("kulala.cmd.shell_utils")
local uri_from_buf = require("test_helper.uri").from_buf

local real_cmd = vim.cmd
-- The tree-sitter parser loads its grammar and queries from files. A unit test may not read files, so every parser the
-- tests create gets empty injection queries (no body or script is parsed as another language), and the grammar is
-- loaded here, before the hermetic helper is active.
local real_get_parser = vim.treesitter.get_parser
local NO_INJECTIONS = {}
for _, lang in ipairs { "comment", "graphql", "javascript", "json", "kulala_http", "lua", "xml" } do
  pcall(vim.treesitter.language.add, lang)
  NO_INJECTIONS[lang] = ""
end
local restores = {} -- { owner, key, value } put back by restore_all()
local started = {} -- the client configs that vim.lsp.start was asked to start

-- Replaces one field for the test that follows; restore_all() puts every replaced field back.
local function swap(owner, key, value)
  table.insert(restores, { owner = owner, key = key, value = rawget(owner, key) })
  rawset(owner, key, value)
end

local function restore_all()
  for i = #restores, 1, -1 do
    rawset(restores[i].owner, restores[i].key, restores[i].value)
  end
  restores = {}
end

-- The commands that a code action runs: `edit` of a file that the doubles hold opens it in a buffer, as the file
-- system would. Every other command runs as it does.
local function run_command(command)
  local path = command:match("^edit (.+)$")
  if not path or D.files[path] == nil then return real_cmd(command) end

  local buf = vim.api.nvim_create_buf(true, false)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_set_current_buf(buf)
  real_cmd("noautocmd file " .. path)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(D.files[path], "\n", { plain = true }))
  vim.bo[buf].filetype = "http"
end

local command_double = setmetatable({}, {
  __call = function(_, command)
    return run_command(command)
  end,
  __index = function(_, name)
    return function(arg)
      return run_command(name .. " " .. arg)
    end
  end,
})

local function open_buf(lines, ft, name)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_set_current_buf(buf)
  real_cmd("noautocmd file " .. (name or ("/unit/lsp-" .. buf .. ".http")))
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines or {})
  vim.bo[buf].filetype = ft or "http"
  DB.set_current_buffer(buf)
  return buf
end

-- The cursor position and the text document of a request, as the editor sends them (line is 1-based).
local function at(buf, line, character)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { line, character or 0 })
  return {
    textDocument = { uri = uri_from_buf(buf) },
    position = { line = line - 1, character = character or 0 },
  }
end

local function started_for(buf)
  ---@param config kulala.test.ServerConfig
  return vim.iter(started):any(function(config)
    return config.bufnr == buf
  end)
end

local function config_for(buf)
  ---@param config kulala.test.ServerConfig
  return vim.iter(started):find(function(config)
    return config.bufnr == buf
  end)
end

-- Asks the in-process server of the buffer, and returns the result it hands back to the client.
local function ask(buf, method, params)
  local server = config_for(buf).cmd { on_exit = function() end }
  local reply = {}
  server.request(method, params, function(err, result)
    reply.err, reply.result = err, result
  end)
  return reply.result, reply.err
end

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function contains(lines, text)
  ---@param line string
  return vim.iter(lines):any(function(line)
    return line:find(text, 1, true) ~= nil
  end)
end

local function find_line(lines, text)
  for i, line in ipairs(lines) do
    if line:find(text, 1, true) then return i end
  end
end

local DOC = {
  "# @name items",
  "GET https://example.test/items",
  "Accept: application/json",
}

describe("editor language server", function()
  before_each(function()
    D.install()
    started = {}
    local curl = vim.system -- the curl double that D.install put in place
    swap(vim, "system", function(cmd, opts, on_exit)
      if cmd[1] ~= "curl" then
        -- a formatter process hands back the text it was given, as a formatter that adds the semicolon after a statement
        local text = type(opts.stdin) == "string" and opts.stdin or ""
        local result = { code = 0, signal = 0, stdout = (text:gsub("([^;%s])(%s*)$", "%1;%2")), stderr = "" }
        if on_exit then on_exit(result) end
        return {
          wait = function()
            return result
          end,
          kill = function() end,
        }
      end
      return curl(cmd, opts, on_exit)
    end)
    swap(vim.treesitter, "get_parser", function(bufnr, lang, opts)
      return real_get_parser(bufnr, lang, vim.tbl_extend("force", opts or {}, { injections = NO_INJECTIONS }))
    end)
    swap(vim.lsp, "start", function(config)
      table.insert(started, config)
      return #started
    end)
    CONFIG.set { debug = 3 }
    CONFIG.get().initialized = true
  end)

  after_each(function()
    restore_all()
    -- the FileType autocmd of CONFIG.setup starts the server for each buffer; a unit test must leave none behind
    vim.api.nvim_create_augroup("Kulala filetype setup", { clear = true })
    D.reset()
  end)

  -- The parser setup of CONFIG.setup asks for the data directory and for the installed parsers; the doubles answer.
  local function setup_config(opts)
    swap(vim.fn, "stdpath", function(kind)
      return "/unit/" .. kind
    end)
    swap(vim.uv, "fs_stat", function()
      return nil
    end)
    CONFIG.setup(opts)
  end

  -- @scenario specs/behaviours/editor-lsp.feature: lsp.filetypes decides which buffers start the language server
  local FILETYPE_ROWS = {
    { configured = "http", opened = "http", starts = true },
    { configured = "http", opened = "rest", starts = false },
  }

  for _, row in ipairs(FILETYPE_ROWS) do
    -- @scenario specs/behaviours/editor-lsp.feature: lsp.filetypes decides which buffers start the language server
    it(
      "starts the language server for a "
        .. row.opened
        .. " buffer: "
        .. tostring(row.starts)
        .. " (lsp.filetypes is "
        .. row.configured
        .. ")",
      function()
        setup_config { global_keymaps = false, lsp = { filetypes = { row.configured } } }

        local buf = open_buf(nil, row.opened)

        assert.are.equal(row.starts, started_for(buf))
      end
    )
  end

  -- @scenario specs/behaviours/editor-lsp.feature: lsp.formatter indent sets the indentation of script blocks
  it("indents the lines of a script block by 4 spaces when lsp.formatter indent is 4", function()
    CONFIG.set { lsp = { formatter = { indent = 4 } } }
    local buf = open_buf {
      "POST https://example.test/items",
      "Content-Type: text/plain",
      "",
      "plain body",
      "",
      "> {%",
      'client.log("done")',
      "%}",
    }
    LSP.start(buf, "http")

    local edits = ask(buf, "textDocument/formatting", { textDocument = { uri = uri_from_buf(buf) } })
    vim.lsp.util.apply_text_edits(edits, buf, "utf-16")

    assert.is_not_nil(find_line(lines_of(buf), '    client.log("done");'))
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: lsp.on_attach runs the configured function for the attached buffer
  it("runs the configured on_attach function with the http buffer when the server attaches to it", function()
    local attached = {}
    CONFIG.set { lsp = {
      on_attach = function(_, bufnr)
        table.insert(attached, bufnr)
      end,
    } }
    local buf = open_buf(DOC)
    LSP.start(buf, "http")

    config_for(buf).on_attach({ id = 1, name = "kulala" }, buf)

    assert.are.same({ buf }, attached)
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: The language server attaches to http, rest, json, yaml and bruno buffers
  for _, filetype in ipairs { "http", "rest", "json", "yaml", "bruno" } do
    -- @scenario specs/behaviours/editor-lsp.feature: The language server attaches to http, rest, json, yaml and bruno buffers
    it("attaches the language server to a " .. filetype .. " buffer with the default lsp.filetypes", function()
      setup_config { global_keymaps = false }

      local buf = open_buf(nil, filetype)

      assert.is_true(started_for(buf))
    end)
  end

  local OFFER_ROWS = {
    {
      feature = "completion",
      check = function(buf)
        local items = ask(buf, "textDocument/completion", at(buf, 2, 4))
        local labels = vim.tbl_map(function(item)
          return item.label
        end, items.items)
        return contains(labels, "example.test/items"), "completion offers the request URL"
      end,
    },
    {
      feature = "hover (K)",
      check = function(buf)
        local hover = ask(buf, "textDocument/hover", at(buf, 2, 0))
        return contains({ hover.contents.value }, "GET https://example.test/items"), "hover shows the request"
      end,
    },
    {
      feature = "symbols",
      check = function(buf)
        local symbols = ask(buf, "textDocument/documentSymbol", { textDocument = { uri = uri_from_buf(buf) } })
        local names = vim.tbl_map(function(symbol)
          return symbol.name
        end, symbols)
        return contains(names, "items"), "the request is a document symbol"
      end,
    },
    {
      feature = "code actions",
      check = function(buf)
        local actions = ask(buf, "textDocument/codeAction", at(buf, 2, 0))
        local titles = vim.tbl_map(function(action)
          return action.title
        end, actions)
        return contains(titles, "Send request") and contains(titles, "Copy as cURL"), "code actions for the request"
      end,
    },
  }

  for _, row in ipairs(OFFER_ROWS) do
    -- @scenario specs/behaviours/editor-lsp.feature: The language server offers completion, hover, symbols and code actions
    it("offers " .. row.feature .. " for a request line of an attached http buffer", function()
      local buf = open_buf(DOC)
      LSP.start(buf, "http")

      local ok, message = row.check(buf)

      assert.is_true(ok, message)
    end)
  end

  local FORMAT_ROWS = {
    { scope = "whole buffer", method = "textDocument/formatting", range = nil, changed = 2, kept = nil },
    { scope = "selected range", method = "textDocument/rangeFormatting", range = { 2, 2 }, changed = 2, kept = 1 },
  }

  local BADLY_INDENTED = {
    "POST   https://example.test/items",
    "Content-Type:    text/plain",
    "",
    "plain body",
  }

  for _, row in ipairs(FORMAT_ROWS) do
    -- @scenario specs/behaviours/editor-lsp.feature: LSP formatting rewrites the whole buffer or only the selected range
    it("formats the " .. row.scope .. " with the language server", function()
      local buf = open_buf(BADLY_INDENTED)
      LSP.start(buf, "http")
      local params = at(buf, row.changed)
      if row.range then
        params.range = {
          start = { line = row.range[1] - 1, character = 0 },
          ["end"] = { line = row.range[2] - 1, character = 0 },
        }
      end

      local edits = ask(buf, row.method, params)
      vim.lsp.util.apply_text_edits(edits, buf, "utf-16")

      local lines = lines_of(buf)
      assert.is_not_nil(find_line(lines, "Content-Type: text/plain"))
      if row.kept then assert.is_not_nil(find_line(lines, "POST   https://example.test/items")) end
      if not row.kept then assert.is_not_nil(find_line(lines, "POST https://example.test/items")) end
    end)
  end

  -- @scenario specs/behaviours/editor-lsp.feature: Folding hides the body lines of a request
  it("folds the request line together with the body lines below it", function()
    local buf = open_buf {
      "POST https://example.test/items",
      "Content-Type: application/json",
      "",
      "{",
      '  "a": 1,',
      "}",
    }
    LSP.start(buf, "http")

    local ranges = ask(buf, "textDocument/foldingRange", { textDocument = { uri = uri_from_buf(buf) } })

    ---@param range lsp.FoldingRange
    local folded = vim.iter(ranges):find(function(range)
      return range.startLine == 0 and range.endLine >= 5
    end)
    assert.is_not_nil(folded)
  end)

  -- @scenario specs/behaviours/editor-lsp.feature: A code action converts a collection file into http requests
  local COLLECTION_ROWS = {
    { format = "JSON collection", path = "/unit/collection.json", ft = "json", from = "postman" },
    { format = "YAML collection", path = "/unit/collection.yaml", ft = "yaml", from = "openapi" },
    { format = "Bruno collection", path = "/unit/collection.bru", ft = "bruno", from = "bruno" },
  }

  for _, row in ipairs(COLLECTION_ROWS) do
    -- @scenario specs/behaviours/editor-lsp.feature: A code action converts a collection file into http requests
    it("converts the " .. row.format .. " into http requests when the Convert to HTTP action is applied", function()
      local converted = row.path:gsub("%.%w+$", ".http")
      local buf = open_buf({ "{}" }, row.ft, row.path)
      swap(FMT, "check_formatter", function()
        return true
      end)
      swap(SHELL, "run", function()
        -- the converter process writes the http file, then prints its path as kulala-fmt does
        D.files[converted] = "GET https://example.test/one\n\n###\n\nPOST https://example.test/two\n"
        local result = { code = 0, signal = 0, stdout = "Converted to " .. converted .. "\n", stderr = "" }
        return {
          wait = function()
            return result
          end,
        }
      end)
      swap(vim, "cmd", command_double)
      swap(vim.fn, "isdirectory", function()
        return 0
      end)
      LSP.start(buf, row.ft)

      local actions = ask(buf, "textDocument/codeAction", at(buf, 1))
      ---@param action lsp.CodeAction
      local convert = vim.iter(actions):find(function(action)
        return action.title == "Convert to HTTP"
      end)
      convert.fn()

      local lines = lines_of(0)
      assert.is_true(contains(lines, "GET https://example.test/one"))
      assert.is_true(contains(lines, "POST https://example.test/two"))
    end)
  end
end)
