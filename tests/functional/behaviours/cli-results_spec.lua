-- Each @scenario line keeps its scenario name verbatim, which can pass 120 columns: no line-length check here.
-- Integration binding of the CLI exit status and message scenarios (specs/behaviours/cli-results.feature). The CLI runs on
-- real files in a scratch folder. curl is the stubbed boundary, because the suite makes no network call.

local Db = require("kulala.db")
local Fs = require("kulala.utils.fs")
local h = require("test_helper")

local function run_cli(args)
  table.insert(args, "--mono")
  _G.arg = args

  local cli = assert(loadfile("lua/cli/kulala_cli.lua"))
  return cli()
end

-- A new folder under the temporary directory. The test removes it.
local function scratch_dir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

local function write(path, content)
  assert(Fs.write_file(path, content))
end

-- Whether the run's output ends with the text given. The output stub drops the line breaks, so the text is checked as one.
local function ends_with(output, text)
  return table.concat(output.log):match(vim.pesc(text) .. "%s*$") ~= nil
end

describe("cli-results", function()
  local curl, system, exit_stub, output, exit_code, dir

  before_each(function()
    h.delete_all_bufs()
    Db.global_update().responses = {}

    exit_stub = stub(os, "exit", function(code)
      exit_code = code
    end)

    curl = h.Curl.stub {}
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })

    output = h.Output.stub()
    dir = scratch_dir()
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    exit_stub:revert()
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/cli-results.feature: The run exits with status 0 when every request succeeds
  it("ends the output with Status: OK and exits with status 0 when every request succeeds", function()
    write(dir .. "/cli.http", "### One\nGET https://api.test/one\n\n### Two\nGET https://api.test/two\n")

    run_cli { dir .. "/cli.http" }

    assert.is_truthy(ends_with(output, "Status: OK"))
    assert.is_same(0, exit_code)
    assert.is_same(2, curl.requests_no)
  end)

  -- @scenario specs/behaviours/cli-results.feature: The run exits with status 1 when any request fails
  it("ends the output with Status: FAIL and exits with status 1 when the second request fails", function()
    write(dir .. "/cli.http", "### One\nGET https://api.test/one\n\n### Two\nGET https://api.test/two\n")
    curl.stub {
      ["https://api.test/two"] = { code = 124, body = "" },
    }

    run_cli { dir .. "/cli.http" }

    assert.is_truthy(ends_with(output, "Status: FAIL"))
    assert.is_same(1, exit_code)
  end)

  -- @scenario specs/behaviours/cli-results.feature: A file that does not exist is named in a message and the run exits with status 1
  it("names the missing file in a File not found message and exits with status 1", function()
    local missing = dir .. "/missing.http"

    run_cli { missing }

    assert.has_string(table.concat(output.log), "File not found: " .. missing)
    assert.is_same(1, exit_code)
  end)

  -- @scenario specs/behaviours/cli-results.feature: A file with no requests is named in a message and the run exits with status 1
  it("names a file with no requests in a message and exits with status 1", function()
    local empty = dir .. "/empty.http"
    write(empty, "# Only a comment\n# And another one\n")

    run_cli { empty }

    assert.has_string(table.concat(output.log), "No requests found in " .. empty)
    assert.is_same(1, exit_code)
  end)

  -- @scenario specs/behaviours/cli-results.feature: A folder with no http files is named in a message and the run exits with status 0
  it("names a folder with no http files in a message and exits with status 0", function()
    local empty = dir .. "/empty"
    vim.fn.mkdir(empty, "p")
    write(empty .. "/notes.txt", "not an http file")

    run_cli { empty }

    assert.has_string(table.concat(output.log), "No HTTP files found in " .. empty)
    assert.is_same(0, exit_code)
  end)

  -- @scenario specs/behaviours/cli-results.feature: The export command with no file prints a message and exits with status 1
  it("prints No input file specified and exits with status 1 when export has no file", function()
    run_cli { "export" }

    assert.has_string(table.concat(output.log), "No input file specified")
    assert.is_same(1, exit_code)
  end)

  -- @scenario specs/behaviours/cli-results.feature: An import or export that reports a failure still exits with status 0
  it("exits with status 0 after an export or an import reports that the file is missing", function()
    local missing = dir .. "/missing.http"

    run_cli { "export", missing }
    assert.has_string(table.concat(output.log), "Folder/File not found: " .. missing)
    assert.is_same(0, exit_code)

    exit_code = nil
    run_cli { "import", "--from", "postman", missing }
    -- the converter's failure is reported on a later turn of the event loop, once the process has ended
    vim.wait(3000, function()
      return table.concat(output.log):find("Formatter error", 1, true) ~= nil
    end, 10)
    assert.has_string(table.concat(output.log), "Formatter error")
    assert.is_same(0, exit_code)
  end)
end)

describe("cli-results outside a Kulala.nvim checkout", function()
  -- @scenario specs/behaviours/cli-results.feature: A run outside any Kulala.nvim checkout asks for the plugin and exits with status 1
  it("runs the script from a folder with no checkout above it, asks for the plugin and exits with status 1", function()
    local folder = scratch_dir()
    local copy = folder .. "/kulala_cli.lua"
    assert(vim.uv.fs_copyfile("lua/cli/kulala_cli.lua", copy, 0))

    local done = vim.system({ vim.v.progpath, "--headless", "-l", copy }, { text = true }):wait()
    vim.fn.delete(folder, "rf")

    assert.is_same(1, done.code)
    assert.has_string(done.stdout .. done.stderr, "Kulala is not found. Please install Kulala.nvim")
  end)
end)
