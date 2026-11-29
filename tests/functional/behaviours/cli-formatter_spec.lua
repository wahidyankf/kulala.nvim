-- Integration binding for cli-formatter.feature. The formatter runs on real buffers parsed by the kulala_http grammar, and the
-- JSON body goes through a real jq process. The question about errors is answered by a stub of the prompt, since a real
-- prompt waits for a key press.
local Diagnostics = require("kulala.cmd.diagnostics")
local config = require("kulala.config")

local buffers = {}
local formatter

-- Loads the formatter again, so that it reads the formatter options of the current test.
local function fresh_formatter()
  package.loaded["kulala.formatter.formatter"] = nil
  return require("kulala.formatter.formatter")
end

local function buffer_with(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  table.insert(buffers, buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  return buf
end

local function lines_of(text)
  return vim.split(text, "\n", { plain = true })
end

local function index_of(lines, text)
  for i, line in ipairs(lines) do
    if line == text then return i end
  end
  return math.huge
end

local function formatted_text(buf, params)
  local result = formatter.format(buf, params)
  return result and result[1] and result[1].newText or ""
end

describe("cli-formatter (integration)", function()
  local snapshot

  setup(function()
    config.setup()
  end)

  before_each(function()
    snapshot = assert:snapshot()
    formatter = fresh_formatter()
  end)

  after_each(function()
    config.options.lsp.formatter.sort.commands = false
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    buffers = {}
    pcall(vim.api.nvim_clear_autocmds, { group = "KulalaDiagnostics", event = { "TextChanged", "TextChangedI" } })
    vim.diagnostic.reset()
    package.loaded["kulala.formatter.formatter"] = nil
    snapshot:revert()
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: Formatting a buffer that starts with a request adds a ### line above it
  it("puts a ### line above a buffer that starts with a request", function()
    local buf = buffer_with { "GET https://api.example.com/users" }

    formatter.format(buf)

    assert.is_same("###", vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1])
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: Formatting adds HTTP/1.1 to request lines and capitalises header names
  it("adds HTTP/1.1 to the request line and capitalises the header name", function()
    local buf = buffer_with { "GET https://api.example.com/users", "content-type: application/json" }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(vim.tbl_contains(lines, "GET https://api.example.com/users HTTP/1.1"))
    assert.is_true(vim.tbl_contains(lines, "Content-Type: application/json"))
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: Variables and metadata are sorted alphabetically by default
  it("lists the variables and the metadata in alphabetical order by default", function()
    local buf = buffer_with {
      "@zeta=1",
      "@alpha=2",
      "",
      "# @title Users",
      "# @name GetUsers",
      "GET https://api.example.com/users",
    }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(index_of(lines, "@alpha = 2") < index_of(lines, "@zeta = 1"))
    assert.is_true(index_of(lines, "# @name GetUsers") < index_of(lines, "# @title Users"))
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: Commands are sorted alphabetically when the commands sort option is on
  it("lists the commands in alphabetical order when the commands sort option is on", function()
    config.options.lsp.formatter.sort.commands = true
    formatter = fresh_formatter()
    local buf = buffer_with { "### Flow", "run #Login", "run #Create", "", "GET https://api.example.com/users" }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(index_of(lines, "run #Create") < index_of(lines, "run #Login"))
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: A query string with five parameters is split onto separate lines
  it("puts each of the five query parameters on its own line", function()
    local buf = buffer_with { "GET https://api.example.com/search?a=1&b=2&c=3&d=4&e=5" }

    local text = formatted_text(buf)

    assert.is_truthy(text:find("\n ?a=1", 1, true))
    assert.is_truthy(text:find("\n &b=2", 1, true))
    assert.is_truthy(text:find("\n &c=3", 1, true))
    assert.is_truthy(text:find("\n &d=4", 1, true))
    assert.is_truthy(text:find("\n &e=5", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: A JSON body is pretty-printed with its keys sorted
  it("prints the JSON body over several lines with its keys sorted", function()
    local buf = buffer_with {
      "POST https://api.example.com/users",
      "Content-Type: application/json",
      "",
      '{"b": 1, "a": {"d": 2, "c": 3}}',
    }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(index_of(lines, '  "a": {') < index_of(lines, '  "b": 1'))
    assert.is_true(#lines > 4)
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: Unquoted variables in a JSON body get quotes
  it("quotes the variable in a JSON body", function()
    local buf =
      buffer_with { "POST https://api.example.com/users", "Content-Type: application/json", "", '{"id": {{userId}}}' }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(vim.tbl_contains(lines, '  "id": "{{userId}}"'))
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: A raw body is kept exactly as written, including its spacing
  it("keeps the raw body with its spacing", function()
    local buf = buffer_with { "POST https://api.example.com/form", "Content-Type: text/plain", "", "name:   Ann" }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(vim.tbl_contains(lines, "name:   Ann"))
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: Formatting a buffer with syntax errors asks first and the default answer is No
  it(
    "asks before formatting a buffer with syntax errors and leaves the buffer unchanged on the default answer",
    function()
      local asked = {}
      stub(vim.fn, "confirm", function(message, _, default)
        table.insert(asked, { message = message, default = default })
        return default
      end)
      local buf = buffer_with { "### Broken", "GET https://api.example.com/users", "@ = " }
      local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      Diagnostics.setup(buf)

      local result = formatter.format(buf)

      assert.is_nil(result)
      assert.is_same(1, #asked)
      assert.has_string(asked[1].message, "Document contains errors")
      assert.is_same(2, asked[1].default)
      assert.is_same(before, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    end
  )

  -- @scenario specs/behaviours/cli-formatter.feature: Range formatting changes only the requests inside the selected range
  it("formats only the request inside the selected range", function()
    local buf = buffer_with {
      "### One",
      "GET https://api.example.com/one",
      "content-type: text/plain",
      "",
      "### Two",
      "GET https://api.example.com/two",
      "content-type: text/plain",
    }
    local params = { range = { start = { line = 1, character = 0 }, ["end"] = { line = 2, character = 0 } } }

    local result = formatter.format(buf, params)
    vim.lsp.util.apply_text_edits(result, buf, "utf-16")

    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.is_true(vim.tbl_contains(lines, "Content-Type: text/plain"))
    assert.is_same(1, #vim.tbl_filter(function(line)
      return line == "content-type: text/plain"
    end, lines))
  end)
end)
