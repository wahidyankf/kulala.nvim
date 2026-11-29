-- Unit binding for cli-formatter.feature. The formatter works on a real in-memory buffer parsed by the kulala_http grammar
-- library, as the editor loads it. The external tools are doubles: jq is a job (jobstart, chansend, jobstop), and the other
-- formatters are processes (vim.system) that answer with the text a test sets. The question about a buffer with errors is a
-- double of vim.fn.confirm that gives the default answer.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Diagnostics = require("kulala.cmd.diagnostics")

-- The tree-sitter grammars load before the hermetic helper is active. Each parse gets empty injection queries, so no
-- query file is read during a test.
local real_get_parser = vim.treesitter.get_parser
local NO_INJECTIONS = {}
for _, lang in ipairs { "comment", "graphql", "javascript", "json", "kulala_http", "lua", "xml" } do
  pcall(vim.treesitter.language.add, lang)
  NO_INJECTIONS[lang] = ""
end

local buffers, tool_runs, tool_replies, jq_runs, jq_input, jq_reply, jq_opts, confirms, available
local formatter

-- Loads the formatter module again, so that it reads the options of this test (it keeps its formatter options at load).
local function load_formatter()
  package.loaded["kulala.formatter.formatter"] = nil
  return require("kulala.formatter.formatter")
end

-- A formatter process: it answers with the test's reply, or with its input unchanged, and reports its exit at once.
local function tool_double(cmd, opts, on_exit)
  table.insert(tool_runs, { cmd = cmd, stdin = opts.stdin })
  local reply = tool_replies[cmd[1]]
  local done = type(reply) == "function" and reply(opts.stdin) or reply or { stdout = opts.stdin }
  done = { code = done.code or 0, signal = 0, stdout = done.stdout or "", stderr = done.stderr or "" }
  if on_exit then on_exit(done) end
  return {
    wait = function()
      return done
    end,
  }
end

local function jq_jobstart(cmd, opts)
  table.insert(jq_runs, cmd)
  jq_opts = opts
  return 1
end

-- jq reads the text it is sent and answers through the job callbacks, as the process does.
local function jq_chansend(_, text)
  table.insert(jq_input, text)
  local reply = jq_reply(text)
  if reply.stderr then jq_opts.on_stderr(1, vim.split(reply.stderr, "\n", { plain = true }), "stderr") end
  if reply.stdout then jq_opts.on_stdout(1, vim.split(reply.stdout, "\n", { plain = true }), "stdout") end
  return #text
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

local function has_line(lines, text)
  return vim.tbl_contains(lines, text)
end

local function index_of(lines, text)
  for i, line in ipairs(lines) do
    if line == text then return i end
  end
  return math.huge
end

-- The text the formatter gives for the whole buffer, or for the range when params are given.
local function formatted_text(buf, params)
  local result = formatter.format(buf, params)
  return result and result[1] and result[1].newText or ""
end

describe("cli-formatter", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()

    local contenttypes = CONFIG.options.contenttypes
    contenttypes["application/json"].formatter = { "jq", "." }
    contenttypes["application/graphql"].formatter = { "prettier", "--stdin-filepath", "file.graphql" }
    contenttypes["application/javascript"].formatter = { "prettier", "--stdin-filepath", "file.js" }
    contenttypes["application/lua"].formatter = { "stylua", "-" }

    buffers, tool_runs, tool_replies = {}, {}, {}
    jq_runs, jq_input, jq_opts = {}, {}, nil
    jq_reply = function(text)
      return { stdout = text }
    end
    confirms, available = {}, {}

    stub(vim.fn, "executable", function(name)
      return available[name] == false and 0 or 1
    end)
    stub(vim.fn, "jobstart", jq_jobstart)
    stub(vim.fn, "chansend", jq_chansend)
    stub(vim.fn, "jobstop", function()
      return 1
    end)
    stub(vim.fn, "confirm", function(message, _, default)
      table.insert(confirms, { message = message, default = default })
      return default
    end)
    available.prettierd = false
    stub(vim, "system", tool_double)
    stub(vim.treesitter, "get_parser", function(bufnr, lang, opts)
      return real_get_parser(bufnr, lang, vim.tbl_extend("force", opts or {}, { injections = NO_INJECTIONS }))
    end)

    formatter = load_formatter()
  end)

  after_each(function()
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    pcall(vim.api.nvim_clear_autocmds, { group = "KulalaDiagnostics", event = { "TextChanged", "TextChangedI" } })
    vim.diagnostic.reset()
    package.loaded["kulala.formatter.formatter"] = nil
    snapshot:revert()
    D.reset()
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

    assert.is_true(has_line(lines, "GET https://api.example.com/users HTTP/1.1"))
    assert.is_true(has_line(lines, "Content-Type: application/json"))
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
    CONFIG.options.lsp.formatter.sort.commands = true
    formatter = load_formatter()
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
    jq_reply = function()
      return { stdout = '{\n  "a": {\n    "c": 3,\n    "d": 2\n  },\n  "b": 1\n}\n' }
    end
    local buf = buffer_with {
      "POST https://api.example.com/users",
      "Content-Type: application/json",
      "",
      '{"b": 1, "a": {"d": 2, "c": 3}}',
    }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(vim.tbl_contains(jq_runs[1], "--sort-keys"))
    assert.is_true(index_of(lines, '  "a": {') < index_of(lines, '  "b": 1'))
    assert.is_true(#lines > 3)
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: Unquoted variables in a JSON body get quotes
  it("quotes the variable in a JSON body before the body is formatted", function()
    jq_reply = function()
      return { stdout = '{\n  "id": "{{userId}}"\n}\n' }
    end
    local buf =
      buffer_with { "POST https://api.example.com/users", "Content-Type: application/json", "", '{"id": {{userId}}}' }

    local lines = lines_of(formatted_text(buf))

    assert.is_truthy(jq_input[1]:find('"id": "{{userId}}"', 1, true))
    assert.is_true(has_line(lines, '  "id": "{{userId}}"'))
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: A raw body is kept exactly as written, including its spacing
  it("keeps the raw body with its spacing", function()
    local buf = buffer_with { "POST https://api.example.com/form", "Content-Type: text/plain", "", "name:   Ann" }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(has_line(lines, "name:   Ann"))
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: A block with no URL is formatted and keeps its variables, metadata and scripts
  it("keeps the variable, the metadata and the pre-request script of a block with no URL", function()
    local buf = buffer_with {
      "### Shared",
      "@ENV_PROJECT = project_name",
      "# @curl-connect-timeout 200",
      "",
      "< {%",
      'console.log("pre request 0");',
      "%}",
    }

    local text = formatted_text(buf)

    assert.is_true(has_line(lines_of(text), "@ENV_PROJECT = project_name"))
    assert.is_true(has_line(lines_of(text), "# @curl-connect-timeout 200"))
    assert.is_truthy(text:find('console.log("pre request 0");', 1, true))
    assert.is_truthy(text:find("< {%", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter.feature: Formatting a buffer with syntax errors asks first and the default answer is No
  it(
    "asks before formatting a buffer with syntax errors and leaves the buffer unchanged on the default answer",
    function()
      local buf = buffer_with { "### Broken", "GET https://api.example.com/users", "@ = " }
      local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      Diagnostics.setup(buf)

      local result = formatter.format(buf)

      assert.is_nil(result)
      assert.is_same(1, #confirms)
      assert.has_string(confirms[1].message, "Document contains errors")
      assert.is_same(2, confirms[1].default)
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
    assert.is_true(has_line(lines, "Content-Type: text/plain"))
    assert.is_same(1, #vim.tbl_filter(function(line)
      return line == "content-type: text/plain"
    end, lines))
  end)
end)
