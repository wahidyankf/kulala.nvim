-- End-to-end examples for the CLI exit status and its messages. Each test runs lua/cli/kulala_cli.lua as its own Neovim
-- process and reads the exit status of that process, along with the text it prints.
local cli = require("e2e.cli_helper")
local helper = require("e2e.helper")

describe("end-to-end: CLI exit status and messages", function()
  local server, scratch

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/cli-results.feature: The run exits with status 0 when every request succeeds
  it("exits with status 0 and ends the output with Status: OK when every request succeeds", function()
    server = helper.start_server {
      ["GET /a"] = { status = 200, body = "{}" },
      ["GET /b"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = { "### A", "GET " .. server.url("/a"), "", "### B", "GET " .. server.url("/b") },
    }

    local result = cli.run { scratch .. "/cli.http" }

    assert.are.equal(0, result.code)
    assert.is_truthy(result.stdout:match("Status: OK%s*$"))
  end)

  -- @scenario specs/behaviours/cli-results.feature: The run exits with status 1 when any request fails
  it("exits with status 1 and ends the output with Status: FAIL when a request fails", function()
    server = helper.start_server {
      ["GET /a"] = { status = 200, body = "{}" },
      ["GET /b"] = { status = 500, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = { "### A", "GET " .. server.url("/a"), "", "### B", "GET " .. server.url("/b") },
    }

    local result = cli.run { scratch .. "/cli.http" }

    assert.are.equal(1, result.code)
    assert.is_truthy(result.stdout:match("Status: FAIL%s*$"))
  end)

  -- @scenario specs/behaviours/cli-results.feature: A file that does not exist is named in a message and the run exits with status 1
  it("names a missing file in a message and exits with status 1", function()
    scratch = cli.scratch { ["other.txt"] = { "x" } }
    local path = vim.fs.normalize(scratch .. "/missing.http")

    local result = cli.run { path }

    assert.are.equal(1, result.code)
    assert.is_truthy(result.text:find("File not found: " .. path, 1, true))
  end)

  -- @scenario specs/behaviours/cli-results.feature: A file with no requests is named in a message and the run exits with status 1
  it("names a file with no requests in a message and exits with status 1", function()
    scratch = cli.scratch { ["empty.http"] = { "# only a comment" } }
    local path = vim.fs.normalize(scratch .. "/empty.http")

    local result = cli.run { path }

    assert.are.equal(1, result.code)
    assert.is_truthy(result.text:find("No requests found in " .. path, 1, true))
  end)

  -- @scenario specs/behaviours/cli-results.feature: A folder with no http files is named in a message and the run exits with status 0
  it("names a folder with no http files in a message and exits with status 0", function()
    scratch = cli.scratch { ["empty/readme.txt"] = { "no requests here" } }
    local path = vim.fs.normalize(scratch .. "/empty")

    local result = cli.run { path }

    assert.are.equal(0, result.code)
    assert.is_truthy(result.text:find("No HTTP files found in " .. path, 1, true))
  end)

  -- @scenario specs/behaviours/cli-results.feature: The export command with no file prints a message and exits with status 1
  it("prints No input file specified and exits with status 1 for export with no file", function()
    local result = cli.run { "export" }

    assert.are.equal(1, result.code)
    assert.is_truthy(result.text:find("No input file specified", 1, true))
  end)

  -- @scenario specs/behaviours/cli-results.feature: A run outside any Kulala.nvim checkout asks for the plugin and exits with status 1
  it("asks for the plugin and exits with status 1 when the script sits outside any checkout", function()
    scratch = cli.scratch { ["detached/cli.http"] = { "### A", "GET http://127.0.0.1:1/a" } }
    local copy = scratch .. "/detached/kulala_cli.lua"
    vim.fn.writefile(vim.fn.readfile(cli.CLI, "b"), copy, "b")

    local result = cli.run({ scratch .. "/detached/cli.http" }, { cli = copy })

    assert.are.equal(1, result.code)
    assert.is_truthy(result.text:find("Kulala is not found. Please install Kulala.nvim", 1, true))
  end)

  -- @scenario specs/behaviours/cli-results.feature: An import or export that reports a failure still exits with status 0
  it("reports a failed export of a missing file and still exits with status 0", function()
    scratch = cli.scratch { ["other.txt"] = { "x" } }
    local path = vim.fs.normalize(scratch .. "/missing.http")

    local result = cli.run { "export", path }

    assert.are.equal(0, result.code)
    assert.is_truthy(result.text:find("Folder/File not found:", 1, true))
  end)
end)
