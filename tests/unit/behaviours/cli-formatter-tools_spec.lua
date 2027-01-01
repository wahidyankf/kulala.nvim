-- Unit binding for cli-formatter-tools.feature. The formatter works on a real in-memory buffer parsed by the kulala_http
-- grammar library. The tools are doubles: jq is a job, and xmllint, oxfmt and stylua are processes (vim.system) that
-- answer with the text a test sets. The pnpm steps that install and build kulala-fmt are processes whose exit a test sets. The copy of
-- the formatter folder and the progress window are stubs, so the cache and the screen are not touched.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Db = require("kulala.db")
local Float = require("kulala.ui.float")
local Fmt = require("kulala.formatter.fmt") -- loaded here, before the hermetic helper, as the module reads node and pnpm at load
local Fs = require("kulala.utils.fs")

local real_get_parser = vim.treesitter.get_parser
local NO_INJECTIONS = {}
for _, lang in ipairs { "comment", "graphql", "javascript", "json", "kulala_http", "lua", "xml" } do
  pcall(vim.treesitter.language.add, lang)
  NO_INJECTIONS[lang] = ""
end

local FMT_DIR = Fs.get_plugin_root_dir() .. "/../../fmt" -- the folder of the formatter sources, as kulala.formatter.fmt reads it
local OVERLAY_DIR = Fs.get_plugin_root_dir() .. "/formatter/fmt-overlay" -- the converter overlay copied over the sources

local buffers, tool_runs, tool_replies, pnpm_runs, pnpm_replies, jq_runs, jq_input, jq_reply, jq_opts, available
local formatter

-- Loads the formatter module again, so that it reads the options of this test (it keeps its formatter options at load).
local function load_formatter()
  package.loaded["kulala.formatter.formatter"] = nil
  return require("kulala.formatter.formatter")
end

-- pnpm answers each step once its callback is scheduled, as the process does: the install, the native build and the build.
local function pnpm_double(cmd, on_exit)
  table.insert(pnpm_runs, cmd)
  local step = vim.tbl_contains(cmd, "install") and "install"
    or vim.tbl_contains(cmd, "node-gyp") and "native"
    or "build"
  local done = pnpm_replies[step] or { code = 0, signal = 0, stdout = "", stderr = "" }
  vim.schedule(function()
    if on_exit then on_exit(done) end
  end)
  return {
    wait = function()
      return done
    end,
  }
end

-- A formatter process: it answers with the test's reply, or with its input unchanged, and reports its exit at once.
local function tool_double(cmd, opts, on_exit)
  if cmd[1]:match("pnpm$") then return pnpm_double(cmd, on_exit) end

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

-- What the user reads: every line the logger printed.
local function messages_have(text)
  ---@param message string
  return vim.iter(D.messages):any(function(message)
    return message:find(text, 1, true) ~= nil
  end)
end

local function formatted_text(buf)
  local result = formatter.format(buf)
  return result and result[1] and result[1].newText or ""
end

-- Sets the install state of the formatter: the installed version differs from the version the plugin ships.
local function installed_version_differs()
  D.files[FMT_DIR .. "/package.json"] = vim.json.encode { version = "2.0.0" }
  D.files[OVERLAY_DIR .. "/package.json"] = "overlay package"
  D.files[OVERLAY_DIR .. "/manifest.json"] =
    vim.json.encode { files = { ["package.json"] = vim.fn.sha256("overlay package") } }
  stub(Fs, "write_file", function()
    return true
  end)
  stub(Fs, "ensure_dir_exists", function() end)
  Db.settings.fmt_build_ver_local = "1.0.0"
  Db.session.fmt_build_ver_repo = nil
  stub(Fs, "copy_dir", function() end)
  stub(Float, "create_progress_float", function()
    return {
      hide = function() end,
    }
  end)
  stub(Fmt, "node_abi", function()
    return "131"
  end)
end

describe("cli-formatter-tools", function()
  local snapshot, saved_version, saved_repo

  before_each(function()
    snapshot = assert:snapshot()
    saved_version, saved_repo = Db.settings.fmt_build_ver_local, Db.session.fmt_build_ver_repo
    D.install()

    local contenttypes = CONFIG.options.contenttypes
    contenttypes["application/json"].formatter = { "jq", "." }
    contenttypes["application/graphql"].formatter = { "oxfmt", "--stdin-filepath", "file.graphql" }
    contenttypes["application/javascript"].formatter = { "oxfmt", "--stdin-filepath", "file.js" }
    contenttypes["application/lua"].formatter = { "stylua", "-" }

    buffers, tool_runs, tool_replies, pnpm_runs, pnpm_replies = {}, {}, {}, {}, {}
    jq_runs, jq_input, jq_opts = {}, {}, nil
    jq_reply = function(text)
      return { stdout = text }
    end
    available = {}

    stub(vim.fn, "executable", function(name)
      return available[name] == false and 0 or 1
    end)
    stub(vim.fn, "jobstart", jq_jobstart)
    stub(vim.fn, "chansend", jq_chansend)
    stub(vim.fn, "jobstop", function()
      return 1
    end)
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
    -- A failed step clears the install flag on the main loop, so a test drains that step before the next test starts.
    vim.wait(2000, function()
      return not vim.g.kulala_fmt_installing
    end, 5)
    Db.settings.fmt_build_ver_local, Db.session.fmt_build_ver_repo = saved_version, saved_repo
    vim.g.kulala_fmt_installing = nil
    package.loaded["kulala.formatter.formatter"] = nil
    snapshot:revert()
    D.reset()
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: An XML body is pretty-printed with xmllint when xmllint is installed
  it("pretty-prints the XML body with xmllint so that the element b is on its own line", function()
    CONFIG.options.contenttypes["application/xml"].formatter = { "xmllint", "--format", "-" }
    tool_replies.xmllint = { stdout = '<?xml version="1.0"?>\n<a>\n  <b>1</b>\n</a>\n' }
    local buf =
      buffer_with { "POST https://api.example.com/xml", "Content-Type: application/xml", "", "<a><b>1</b></a>" }

    local lines = lines_of(formatted_text(buf))

    assert.is_same({ "xmllint", "--format", "-" }, tool_runs[1].cmd)
    assert.is_same("<a><b>1</b></a>", tool_runs[1].stdin)
    assert.is_true(has_line(lines, "  <b>1</b>"))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A GraphQL body is pretty-printed with oxfmt when oxfmt is installed
  it("pretty-prints the GraphQL body with oxfmt so that the query is printed over several lines", function()
    tool_replies.oxfmt = { stdout = "query Users {\n  users {\n    id\n    name\n  }\n}\n" }
    local buf =
      buffer_with { "GRAPHQL https://api.example.com/graphql HTTP/1.1", "", "query {", "  users { id name }", "}" }

    local lines = lines_of(formatted_text(buf))

    assert.is_same("oxfmt", tool_runs[1].cmd[1])
    assert.is_same("query {\n  users { id name }\n}", tool_runs[1].stdin)
    assert.is_true(has_line(lines, "  users {"))
    assert.is_true(has_line(lines, "    id"))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: Each script block is formatted by the tool for its language
  it("formats the Lua script block with stylua and the JavaScript script block with oxfmt", function()
    tool_replies.stylua = { stdout = "-- lua\nlocal x = 1\n" }
    tool_replies.oxfmt = { stdout = "const a = 1;\n" }
    local buf = buffer_with {
      "### Lua",
      "GET https://api.example.com/users",
      "< {%",
      "-- lua",
      "local  x=1",
      "%}",
      "",
      "### JS",
      "GET https://api.example.com/users",
      "",
      "> {%",
      "const a=1",
      "%}",
    }

    local text = formatted_text(buf)

    local stdin_of = {}
    for _, run in ipairs(tool_runs) do
      stdin_of[run.cmd[1]] = run.stdin
    end
    assert.is_same("-- lua\nlocal  x=1", stdin_of.stylua)
    assert.is_same("const a=1", stdin_of.oxfmt)
    assert.is_truthy(text:find("local x = 1", 1, true))
    assert.is_truthy(text:find("const a = 1;", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: Invalid JSON prints a formatter error with the 1-based line and keeps the body
  it("prints a formatter error with the 1-based line and keeps the body as written", function()
    jq_reply = function()
      return { stderr = "parse error: Invalid literal at line 1, column 3" }
    end
    local buf = buffer_with {
      "### Bad JSON",
      "POST https://api.example.com/items",
      "Content-Type: application/json",
      "",
      "{ bad json",
    }

    local text = formatted_text(buf)

    assert.is_true(messages_have("Formatter error for json at line 5"))
    assert.is_truthy(text:find("{ bad json", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A missing jq prints a failed-to-start message for json
  it("prints a failed-to-start message for json when jq is not installed", function()
    available.jq = false
    local buf = buffer_with { "POST https://api.example.com/items", "Content-Type: application/json", "", "{}" }

    formatted_text(buf)

    assert.is_true(messages_have("Failed to start formatter for json"))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A missing formatter tool leaves the text unchanged and shows a warning
  it("leaves the XML body unchanged and warns that xmllint is not available", function()
    available.xmllint = false
    -- The XML formatter comes from the defaults, which are read when they load: a fresh load with xmllint missing is taken here.
    local saved = package.loaded["kulala.config.defaults"]
    package.loaded["kulala.config.defaults"] = nil
    local fresh = require("kulala.config.defaults")
    package.loaded["kulala.config.defaults"] = saved
    local xml = fresh.contenttypes["application/xml"]
    assert(type(xml) == "table")
    CONFIG.options.contenttypes["application/xml"] = vim.deepcopy(xml)
    local buf = buffer_with { "POST https://api.example.com/xml", "Content-Type: application/xml", "", "<a/>" }

    local text = formatted_text(buf)

    assert.is_true(has_line(lines_of(text), "<a/>"))
    assert.is_true(messages_have("Formatting failed: xmllint is not available."))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: The first use of the formatter installs kulala-fmt with pnpm and says it is updating
  it("says it is updating and installs kulala-fmt with pnpm when the installed version differs", function()
    installed_version_differs()
    local identity = Fmt.build_identity()

    Fmt.check_formatter()
    vim.wait(2000, function()
      return Db.settings.fmt_build_ver_local == identity
    end, 10)

    assert.is_true(messages_have("Updating formatter...please wait"))
    assert.is_true(vim.tbl_contains(pnpm_runs[1], "install"))
    assert.is_true(vim.tbl_contains(pnpm_runs[2], "node-gyp"))
    assert.is_true(vim.tbl_contains(pnpm_runs[3], "build"))
    assert.is_same(identity, Db.settings.fmt_build_ver_local)
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A pnpm install or build failure prints a formatter error
  it("prints Formatter install failed with the pnpm install command when the install step fails", function()
    installed_version_differs()
    pnpm_replies.install = { code = 1, signal = 0, stdout = "", stderr = "ERR_PNPM_FETCH_404" }

    Fmt.check_formatter()
    vim.wait(2000, function()
      return messages_have("Formatter install failed:")
    end, 10)

    assert.is_true(messages_have("Formatter install failed:"))
    assert.is_true(messages_have(table.concat(pnpm_runs[#pnpm_runs], " ")))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A pnpm install or build failure prints a formatter error
  it("prints Formatter build failed with the pnpm build command when the build step fails", function()
    installed_version_differs()
    pnpm_replies.build = { code = 1, signal = 0, stdout = "", stderr = "build error" }

    Fmt.check_formatter()
    vim.wait(2000, function()
      return messages_have("Formatter build failed:")
    end, 10)

    assert.is_true(messages_have("Formatter build failed:"))
    assert.is_true(messages_have(table.concat(pnpm_runs[#pnpm_runs], " ")))
  end)
end)
