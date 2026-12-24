-- Integration binding for cli-import.feature. The CLI entry point runs as a process would: its real argument parsing, a real
-- folder or file on disk, and the converter as a real process (stand-ins for node and pnpm, see fake_tools). The converted file is opened
-- as a real buffer, so the text the user sees is read from disk.
---@diagnostic disable: undefined-field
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
local dir, log

local function fresh_cli_run(args)
  package.loaded["kulala.formatter.fmt"] = nil -- the formatter module reads the node and pnpm paths when it loads
  local Fmt = require("kulala.formatter.fmt")
  stub(Fmt, "check_formatter", true) -- the update step is not under test here; see the formatter tools binding
  stub(require("kulala.parser.scripts.engines.javascript"), "install_dependencies", true)

  _G.arg = vim.list_extend(vim.deepcopy(args), { "--mono" })
  local cli = loadfile("lua/cli/kulala_cli.lua")
  return cli()
end

local function calls()
  return vim.fn.filereadable(log) == 1 and vim.fn.readfile(log) or {}
end

-- The buffer that the editor opened for the converted file, read from the buffer the user sees.
local function opened_text(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(buf) == path then
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    end
  end
end

describe("cli-import (integration)", function()
  local output, exit_stub, snapshot

  setup(function()
    config.setup()
  end)

  before_each(function()
    snapshot = assert:snapshot()
    dir = vim.fn.tempname()
    log = fake_tools(dir)
    output = h.Output.stub()
    exit_stub = stub(os, "exit", function() end)
  end)

  after_each(function()
    output.reset()
    exit_stub:revert()
    snapshot:revert()
    package.loaded["kulala.formatter.fmt"] = nil
    vim.env.PATH = saved_path
    h.delete_all_bufs()
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/cli-import.feature: The import command converts a collection named with the from option
  it("converts the Postman collection named with the from option into the HTTP file the editor opens", function()
    local path = dir .. "/collection.json"
    vim.fn.writefile({ '{"info":{"name":"Get users"}}' }, path)

    fresh_cli_run { "import", path, "-f", "postman" }

    assert.is_truthy(calls()[1]:find("--from postman " .. path, 1, true))
    assert.is_same("GET https://example.test/one", opened_text(dir .. "/collection.http"))
  end)

  -- @scenario specs/behaviours/cli-import.feature: Without the from option a JSON input is read as a Postman collection
  it("reads a JSON input as a Postman collection when no from option is given", function()
    local path = dir .. "/collection.json"
    vim.fn.writefile({ "{}" }, path)

    fresh_cli_run { "import", path }

    assert.is_truthy(calls()[1]:find("--from postman " .. path, 1, true))
    assert.is_same("GET https://example.test/one", opened_text(dir .. "/collection.http"))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A yaml or yml input is always read as OpenAPI whatever the from option says
  it("reads a yaml input as OpenAPI even when the from option names postman", function()
    local path = dir .. "/api.yaml"
    vim.fn.writefile({ "openapi: 3.0.0" }, path)

    fresh_cli_run { "import", path, "-f", "postman" }

    assert.is_truthy(calls()[1]:find("--from openapi " .. path, 1, true))
    assert.is_same("GET https://example.test/one", opened_text(dir .. "/api.http"))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A bruno input imports its folder as a Bruno collection
  it("converts the whole shop.bruno folder as a Bruno collection", function()
    local folder = dir .. "/shop.bruno"
    vim.fn.mkdir(folder, "p")
    vim.fn.writefile({ "meta { name: shop }" }, folder .. "/collection.bru")

    fresh_cli_run { "import", folder }

    assert.is_truthy(calls()[1]:find("--from bruno " .. folder, 1, true))
    assert.is_same("GET https://example.test/one", opened_text(dir .. "/shop.http"))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A successful import prints the converter summary
  it("prints the converter summary after a successful import", function()
    local path = dir .. "/collection.json"
    vim.fn.writefile({ "{}" }, path)

    fresh_cli_run { "import", path }

    assert.is_truthy(table.concat(output.log, "\n"):find("Converted PostMan Collection", 1, true))
  end)

  -- @scenario specs/behaviours/cli-import.feature: A converter failure prints a Formatter error with the converter error text
  it("prints a Formatter error with the converter error text when the conversion fails", function()
    local path = dir .. "/broken.json"
    vim.fn.writefile({ "{}" }, path)

    fresh_cli_run { "import", path }
    -- the converter's error is logged on a later turn of the event loop, once the process has ended
    vim.wait(3000, function()
      return table.concat(output.log, "\n"):find("Invalid collection: no item array", 1, true) ~= nil
    end, 10)

    local text = table.concat(output.log, "\n")
    assert.is_truthy(text:find("Formatter error:", 1, true))
    assert.is_truthy(text:find("Invalid collection: no item array", 1, true))
    assert.is_nil(opened_text(dir .. "/broken.http"))
  end)
end)
