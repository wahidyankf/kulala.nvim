-- Each @scenario line keeps its scenario name verbatim, which can pass 120 columns: no line-length check here.
-- Unit binding of the CLI exit status and message scenarios (specs/behaviours/cli-results.feature). The run goes through
-- the real CLI entry point; the file system, the process runner and the output streams are doubles (see
-- tests/unit/behaviours/cli_doubles.lua and doubles.lua).

local D = require("unit.behaviours.doubles")
local Db = require("kulala.db")
local Fmt = require("kulala.formatter.fmt")
local X = require("unit.behaviours.cli_doubles")
local replace = require("test_helper.replace").replace

local function http(...)
  return table.concat({ ... }, "\n")
end

-- The lines the run wrote to standard output, without the colour codes.
local function lines_of(text)
  return vim.split((text:gsub("\27%[[%d;]*m", "")), "\n", { trimempty = true })
end

-- Everything a user reads from a run: standard output, standard error and the messages the logger printed.
-- The directories the run sees: a folder is any path that some in-memory file lies under.
local function is_dir(path)
  for file in pairs(D.files) do
    if file:sub(1, #path + 1) == path .. "/" then return true end
  end
  return false
end

-- The kulala-fmt process: the converter answers with the result given here, and the callback of the call receives it.
local function fmt_process(answer)
  rawset(vim, "system", function(_, _, on_exit)
    local system = { code = answer.code, stdout = answer.stdout or "", stderr = answer.stderr or "", signal = 0 }
    if on_exit then on_exit(system) end
    return {
      wait = function()
        return system
      end,
    }
  end)
end

local function shown(run)
  return table.concat({ run.out, run.err, table.concat(D.messages, "\n") }, "\n")
end

describe("cli-results", function()
  local saved_version, saved_node_abi

  before_each(function()
    D.install()
    X.install()
    saved_node_abi = Fmt.node_abi
    replace(Fmt, "node_abi", function()
      return "131"
    end)
    rawset(vim.fn, "isdirectory", function(path)
      return is_dir(path) and 1 or 0
    end)
    D.formatter_build_current('{ "version": "1.0.0" }')
    saved_version = Db.settings.fmt_build_ver_local
    Db.settings.fmt_build_ver_local = Fmt.build_identity()
  end)

  after_each(function()
    Fmt.node_abi = saved_node_abi
    Db.settings.fmt_build_ver_local = saved_version
    X.reset()
    D.reset()
  end)

  -- @scenario specs/behaviours/cli-results.feature: The run exits with status 0 when every request succeeds
  it("ends the output with Status: OK and exits with status 0 when every request succeeds", function()
    D.files["/unit/p/cli.http"] =
      http("### One", "GET https://api.test/one", "", "### Two", "POST https://api.test/two")

    local run = X.run { "/unit/p/cli.http" }
    local lines = lines_of(run.out)

    assert.is_same("Status: OK", lines[#lines])
    assert.is_same(0, run.exit)
  end)

  -- @scenario specs/behaviours/cli-results.feature: The run exits with status 1 when any request fails
  it("ends the output with Status: FAIL and exits with status 1 when the second request fails", function()
    D.files["/unit/p/cli.http"] =
      http("### One", "GET https://api.test/one", "", "### Two", "POST https://api.test/two")
    D.replies["https://api.test/two"] = { stats = '{ "response_code": 500 }' }

    local run = X.run { "/unit/p/cli.http" }
    local lines = lines_of(run.out)

    assert.is_same("Status: FAIL", lines[#lines])
    assert.is_same(1, run.exit)
  end)

  -- @scenario specs/behaviours/cli-results.feature: A file that does not exist is named in a message and the run exits with status 1
  it("names the missing file in a File not found message and exits with status 1", function()
    local run = X.run { "/unit/p/missing.http" }

    assert.has_string(shown(run), "File not found: /unit/p/missing.http")
    assert.is_same(1, run.exit)
  end)

  -- @scenario specs/behaviours/cli-results.feature: A file with no requests is named in a message and the run exits with status 1
  it("names a file with no requests in a message and exits with status 1", function()
    D.files["/unit/p/empty.http"] = http("# Only a comment", "# And another one")

    local run = X.run { "/unit/p/empty.http" }

    assert.has_string(shown(run), "No requests found in /unit/p/empty.http")
    assert.is_same(1, run.exit)
  end)

  -- @scenario specs/behaviours/cli-results.feature: A folder with no http files is named in a message and the run exits with status 0
  it("names a folder with no http files in a message and exits with status 0", function()
    D.files["/unit/empty/notes.txt"] = "not an http file"

    local run = X.run { "/unit/empty" }

    assert.has_string(shown(run), "No HTTP files found in /unit/empty")
    assert.is_same(0, run.exit)
  end)

  -- @scenario specs/behaviours/cli-results.feature: A run outside any Kulala.nvim checkout asks for the plugin and exits with status 1
  it("asks for Kulala.nvim and exits with status 1 when the script has no checkout above it", function()
    local CLI = require("cli.kulala_cli")
    local find_root = CLI.host.root
    CLI.host.root = function()
      return nil
    end

    local ok, err = pcall(CLI.init)
    CLI.host.root = find_root

    assert.is_false(ok)
    ---@cast err { cli_exit: integer }
    assert.is_same(1, err.cli_exit)
    assert.has_string(table.concat(D.messages, "\n"), "Kulala is not found. Please install Kulala.nvim")
  end)

  -- @scenario specs/behaviours/cli-results.feature: The export command with no file prints a message and exits with status 1
  it("prints No input file specified and exits with status 1 when export has no file", function()
    local run = X.run { "export" }

    assert.has_string(shown(run), "No input file specified")
    assert.is_same(1, run.exit)
  end)

  -- @scenario specs/behaviours/cli-results.feature: An import or export that reports a failure still exits with status 0
  it("exits with status 0 after an export or an import reports that the file is missing", function()
    local rows = {
      { command = "export", args = { "export", "/unit/p/missing.http" } },
      { command = "import", args = { "import", "--from", "postman", "/unit/p/missing.http" } },
    }

    local reports = { "Folder/File not found: /unit/p/missing.http", "Formatter error: Code: 1" }

    for i, row in ipairs(rows) do
      D.messages = {}
      fmt_process { code = 1, stderr = "File not found" }
      local run = X.run(row.args)

      assert.has_string(shown(run), reports[i], row.command)
      assert.is_same(0, run.exit, row.command)
    end
  end)
end)
