-- Integration binding for cli-formatter-tools.feature. The formatter tools are the pinned binaries of the test runner (xmllint,
-- oxfmt, stylua and jq), run as real processes. A tool is shown missing by a PATH with an empty folder first. The pnpm
-- steps run stand-ins for node and pnpm on PATH (see fake_tools), and the formatter copies its sources into a folder of the test.
local Db = require("kulala.db")
local Fs = require("kulala.utils.fs")
local config = require("kulala.config")
local h = require("test_helper")

-- Stand-ins for node and pnpm: node runs the converter (cli.cjs) and pnpm installs and builds it. Each call is recorded,
-- the converter writes the converted file, and the step the test names fails. They are real processes; no network is used.
local FAKE_NODE = [[#!/bin/sh
case "$1" in
  -p) [ "$2" = process.versions.modules ] && { echo 131; exit 0; }; exit 1 ;;
  *cli.cjs) ;;
  *) exit 1 ;;
esac
printf '%s\n' "node $*" >> "$FAKE_TOOLS_LOG"
shift
from=""
prev=""
for arg; do
  if [ "$prev" = "--from" ]; then from="$arg"; fi
  prev="$arg"
done
for last; do :; done
case "$last" in
  *broken*) echo "Invalid collection: no item array" >&2; exit 1 ;;
esac
out="${last%.*}.http"
printf 'GET https://example.test/one\n' > "$out"
case "$from" in
  postman) name=PostMan ;;
  openapi) name=OpenAPI ;;
  bruno) name=Bruno ;;
  *) name=$from ;;
esac
echo "Converted $name Collection $last to $out"
exit 0
]]

local FAKE_PNPM = [[#!/bin/sh
printf '%s\n' "pnpm $*" >> "$FAKE_TOOLS_LOG"
dir=""
prev=""
for arg; do
  if [ "$prev" = "--dir" ]; then dir="$arg"; fi
  prev="$arg"
done
case "$*" in
  *install*)
    [ "$FAKE_PNPM_FAIL" = install ] && { echo "ERR_PNPM_FETCH_404" >&2; exit 1; }
    exit 0 ;;
  *node-gyp*) exit 0 ;;
  *"run build"*)
    [ "$FAKE_PNPM_FAIL" = build ] && { echo "build failed" >&2; exit 1; }
    mkdir -p "$dir/dist" && : > "$dir/dist/cli.cjs"
    exit 0 ;;
esac
exit 0
]]

-- Puts the stand-ins first on PATH for one test, and returns the path of their call log.
local function fake_tools(dir)
  vim.fn.mkdir(dir, "p")
  for name, text in pairs { node = FAKE_NODE, pnpm = FAKE_PNPM } do
    vim.fn.writefile(vim.split(text, "\n", { plain = true }), dir .. "/" .. name)
    vim.fn.setfperm(dir .. "/" .. name, "rwxr-xr-x")
  end
  local log = dir .. "/tool-calls.log"
  vim.env.FAKE_TOOLS_LOG = log
  vim.env.PATH = dir .. ":" .. vim.env.PATH
  return log
end

local saved_path = vim.env.PATH
local saved_settings, saved_repo

local buffers = {}

local function buffer_with(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  table.insert(buffers, buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  return buf
end

local function lines_of(text)
  return vim.split(text, "\n", { plain = true })
end

local function formatted_text(buf)
  package.loaded["kulala.formatter.formatter"] = nil
  local formatter = require("kulala.formatter.formatter")
  local result = formatter.format(buf)
  return result and result[1] and result[1].newText or ""
end

local function empty_path()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.env.PATH = dir
end

local function calls(log)
  return vim.fn.filereadable(log) == 1 and vim.fn.readfile(log) or {}
end

-- The text the user reads: every line the logger printed during the test.
local function shown(output)
  return table.concat(output.log, "\n")
end

describe("cli-formatter-tools (integration)", function()
  local snapshot, output, dir

  setup(function()
    config.setup()
  end)

  before_each(function()
    snapshot = assert:snapshot()
    output = h.Output.stub()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    saved_settings, saved_repo = Db.settings.fmt_build_ver_local, Db.session.fmt_build_ver_repo

    local contenttypes = config.options.contenttypes
    contenttypes["application/json"].formatter = { "jq", "." }
    contenttypes["application/xml"].formatter = { "xmllint", "--format", "-" }
    contenttypes["application/graphql"].formatter = { "oxfmt", "--stdin-filepath", "file.graphql" }
    contenttypes["application/javascript"].formatter = { "oxfmt", "--stdin-filepath", "file.js" }
    contenttypes["application/lua"].formatter = { "stylua", "-" }
  end)

  after_each(function()
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    buffers = {}
    Db.settings.fmt_build_ver_local, Db.session.fmt_build_ver_repo = saved_settings, saved_repo
    vim.g.kulala_fmt_installing = nil
    vim.env.FAKE_PNPM_FAIL = nil
    vim.env.PATH = saved_path
    output.reset()
    snapshot:revert()
    -- Reverting the stub of "write" leaves the inherited method as an own field, which would be written into the
    -- settings file as a function; the metatable provides the method, so the own field goes.
    rawset(Db.settings, "write", nil)
    package.loaded["kulala.formatter.fmt"] = nil
    package.loaded["kulala.formatter.formatter"] = nil
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: An XML body is pretty-printed with xmllint when xmllint is installed
  it("pretty-prints the XML body with xmllint so that the element b is on its own line", function()
    local buf =
      buffer_with { "POST https://api.example.com/xml", "Content-Type: application/xml", "", "<a><b>1</b></a>" }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(vim.tbl_contains(lines, "  <b>1</b>"))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A GraphQL body is pretty-printed with oxfmt when oxfmt is installed
  it("pretty-prints the GraphQL body with oxfmt so that the query is printed over several lines", function()
    local buf =
      buffer_with { "GRAPHQL https://api.example.com/graphql HTTP/1.1", "", "query {", "  users { id name }", "}" }

    local lines = lines_of(formatted_text(buf))

    assert.is_true(vim.tbl_contains(lines, "  users {"))
    assert.is_true(vim.tbl_contains(lines, "    id"))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: Each script block is formatted by the tool for its language
  it("formats the Lua script block with stylua and the JavaScript script block with oxfmt", function()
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

    assert.is_truthy(text:find("local x = 1", 1, true))
    assert.is_truthy(text:find("const a = 1;", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: Invalid JSON prints a formatter error with the 1-based line and keeps the body
  it("prints a formatter error with the 1-based line and keeps the body as written", function()
    local buf = buffer_with {
      "### Bad JSON",
      "POST https://api.example.com/items",
      "Content-Type: application/json",
      "",
      "{ bad json",
    }

    local text = formatted_text(buf)

    assert.is_truthy(shown(output):find("Formatter error for json at line 5", 1, true))
    assert.is_truthy(text:find("{ bad json", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A missing jq prints a failed-to-start message for json
  it("prints a failed-to-start message for json when jq is not installed", function()
    empty_path()
    local buf = buffer_with { "POST https://api.example.com/items", "Content-Type: application/json", "", "{}" }

    formatted_text(buf)

    assert.is_truthy(shown(output):find("Failed to start formatter for json", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A missing formatter tool leaves the text unchanged and shows a warning
  it("leaves the XML body unchanged and warns that xmllint is not available", function()
    empty_path()
    local buf = buffer_with { "POST https://api.example.com/xml", "Content-Type: application/xml", "", "<a/>" }

    local text = formatted_text(buf)

    assert.is_true(vim.tbl_contains(lines_of(text), "<a/>"))
    assert.is_truthy(shown(output):find("Formatting failed: xmllint is not available.", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: The first use of the formatter installs kulala-fmt with pnpm and says it is updating
  it("says it is updating and installs kulala-fmt with pnpm when the installed version differs", function()
    local log = fake_tools(vim.fn.tempname())
    stub(Fs, "get_plugin_tmp_dir", function()
      return dir
    end)
    Db.settings.fmt_build_ver_local = "0.0.0"
    Db.session.fmt_build_ver_repo = nil
    stub(Db.settings, "write", function(_, values)
      for key, value in pairs(values) do
        Db.settings[key] = value
      end
    end)
    package.loaded["kulala.formatter.fmt"] = nil
    local Fmt = require("kulala.formatter.fmt")
    local repo_version = Fmt.build_identity()

    Fmt.check_formatter()
    vim.wait(20000, function()
      return Db.settings.fmt_build_ver_local == repo_version
    end, 20)

    local steps = calls(log)
    assert.is_truthy(shown(output):find("Updating formatter...please wait", 1, true))
    assert.is_truthy(steps[1]:find("install --frozen-lockfile", 1, true))
    assert.is_truthy(steps[2]:find("exec node-gyp", 1, true))
    assert.is_truthy(steps[3]:find("run build", 1, true))
    assert.is_same(repo_version, Db.settings.fmt_build_ver_local)
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A pnpm install or build failure prints a formatter error
  it("prints Formatter install failed with the pnpm install command when the install step fails", function()
    fake_tools(vim.fn.tempname())
    vim.env.FAKE_PNPM_FAIL = "install"
    stub(Fs, "get_plugin_tmp_dir", function()
      return dir
    end)
    Db.settings.fmt_build_ver_local = "0.0.0"
    Db.session.fmt_build_ver_repo = nil
    package.loaded["kulala.formatter.fmt"] = nil
    local Fmt = require("kulala.formatter.fmt")

    Fmt.check_formatter()
    vim.wait(20000, function()
      return shown(output):find("Formatter install failed:", 1, true) ~= nil
    end, 20)

    assert.is_truthy(shown(output):find("Formatter install failed:", 1, true))
    assert.is_truthy(shown(output):find("install --frozen-lockfile", 1, true))
  end)

  -- @scenario specs/behaviours/cli-formatter-tools.feature: A pnpm install or build failure prints a formatter error
  it("prints Formatter build failed with the pnpm build command when the build step fails", function()
    fake_tools(vim.fn.tempname())
    vim.env.FAKE_PNPM_FAIL = "build"
    stub(Fs, "get_plugin_tmp_dir", function()
      return dir
    end)
    Db.settings.fmt_build_ver_local = "0.0.0"
    Db.session.fmt_build_ver_repo = nil
    package.loaded["kulala.formatter.fmt"] = nil
    local Fmt = require("kulala.formatter.fmt")

    Fmt.check_formatter()
    vim.wait(20000, function()
      return shown(output):find("Formatter build failed:", 1, true) ~= nil
    end, 20)

    assert.is_truthy(shown(output):find("Formatter build failed:", 1, true))
    assert.is_truthy(shown(output):find("run build", 1, true))
  end)
end)
