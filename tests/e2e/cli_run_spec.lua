-- End-to-end examples for the CLI request selection. Each test runs lua/cli/kulala_cli.lua as its own Neovim process,
-- against a .http file in a scratch folder. The real curl sends each request to a loopback server that this spec
-- starts, so a test asserts what the process printed and what the server received.
local cli = require("e2e.cli_helper")
local helper = require("e2e.helper")

-- The requests the server received, as "METHOD target", in the order received.
local function sent(server)
  return vim.tbl_map(
    ---@param request kulala.test.ReceivedRequest
    function(request)
      return request.method .. " " .. request.target
    end,
    server.requests
  )
end

describe("end-to-end: CLI request selection", function()
  local server, scratch

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/cli-run.feature: Every request in a file is sent and the output ends with a status line
  it("sends every request in a file and ends the output with a status line", function()
    server = helper.start_server {
      ["GET /get"] = { status = 200, body = "{}" },
      ["POST /create"] = { status = 200, body = "{}" },
      ["DELETE /delete"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = {
        "### Get",
        "GET " .. server.url("/get"),
        "",
        "### Create",
        "POST " .. server.url("/create"),
        "",
        "### Delete",
        "DELETE " .. server.url("/delete"),
        "",
      },
    }

    local result = cli.run { scratch .. "/cli.http" }

    assert.are.same({ "GET /get", "POST /create", "DELETE /delete" }, sent(server))
    assert.is_truthy(result.stdout:match("Status: OK%s*$"))
  end)

  -- @scenario specs/behaviours/cli-run.feature: A folder run sends top-level .http files and skips .rest files and subfolders
  it("sends the top-level .http files of a folder and skips .rest files and subfolders", function()
    server = helper.start_server {
      ["GET /a"] = { status = 200, body = "{}" },
      ["GET /b"] = { status = 200, body = "{}" },
      ["GET /c"] = { status = 200, body = "{}" },
      ["GET /d"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["api/a.http"] = { "### A", "GET " .. server.url("/a") },
      ["api/b.http"] = { "### B", "GET " .. server.url("/b") },
      ["api/c.rest"] = { "### C", "GET " .. server.url("/c") },
      ["api/nested/d.http"] = { "### D", "GET " .. server.url("/d") },
    }

    cli.run { scratch .. "/api" }

    local got = sent(server)
    table.sort(got)
    assert.are.same({ "GET /a", "GET /b" }, got)
  end)

  -- @scenario specs/behaviours/cli-run.feature: Several files given in one call run one after another in the order given
  it("runs the files given in one call one after another in the order given", function()
    server = helper.start_server {
      ["GET /first"] = { status = 200, body = "{}" },
      ["GET /second"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["first.http"] = { "### First", "GET " .. server.url("/first") },
      ["second.http"] = { "### Second", "GET " .. server.url("/second") },
    }

    cli.run { scratch .. "/second.http", scratch .. "/first.http" }

    assert.are.same({ "GET /second", "GET /first" }, sent(server))
  end)

  -- @scenario specs/behaviours/cli-run.feature: The name filter sends only the requests whose name matches exactly
  it("sends only the request whose name matches the name filter exactly", function()
    server = helper.start_server {
      ["GET /login"] = { status = 200, body = "{}" },
      ["GET /refresh"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = {
        "### Login",
        "GET " .. server.url("/login"),
        "",
        "### Login Refresh",
        "GET " .. server.url("/refresh"),
        "",
      },
    }

    cli.run { scratch .. "/cli.http", "-n", "Login" }

    assert.are.same({ "GET /login" }, sent(server))
  end)

  -- @scenario specs/behaviours/cli-run.feature: The line filter sends only the request shown at that Line in the list
  it("sends only the request shown at the line the list option prints for it", function()
    server = helper.start_server {
      ["GET /get"] = { status = 200, body = "{}" },
      ["POST /post"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = {
        "### Get",
        "GET " .. server.url("/get"),
        "",
        "### Post",
        "POST " .. server.url("/post"),
        "",
      },
    }
    local file = scratch .. "/cli.http"

    local listed = cli.run { file, "--list" }
    assert.are.same({}, sent(server))
    local post_line
    for _, line in ipairs(cli.lines(listed.stdout)) do
      if line:find("Post", 1, true) then post_line = line:match("^%s*(%d+)") end
    end
    assert.is_truthy(post_line)

    cli.run { file, "-l", post_line }

    assert.are.same({ "POST /post" }, sent(server))
  end)

  -- @scenario specs/behaviours/cli-run.feature: The list option prints a Line, Name and URL table per file and sends nothing
  it("prints a Line, Name and URL table for the file and sends no request", function()
    server = helper.start_server {
      ["GET /get"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = {
        "### Get",
        "GET " .. server.url("/get"),
        "",
        "### Post",
        "POST " .. server.url("/post"),
        "",
      },
    }
    local file = vim.fs.normalize(scratch .. "/cli.http")

    local result = cli.run { file, "--list" }

    assert.is_truthy(result.stdout:find("File: " .. file, 1, true))
    assert.is_truthy(result.stdout:find("Line", 1, true))
    assert.is_truthy(result.stdout:find("Name", 1, true))
    assert.is_truthy(result.stdout:find("URL", 1, true))
    assert.is_truthy(result.stdout:find("Get", 1, true))
    assert.is_truthy(result.stdout:find("Post", 1, true))
    assert.are.same({}, sent(server))
  end)

  -- @scenario specs/behaviours/cli-run.feature: Requests without a URL, such as variable-only blocks, are not sent
  it("sends only the GET request and not the variable-only block", function()
    server = helper.start_server {
      ["GET /get"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = {
        "### Vars",
        "@token = abc",
        "",
        "### Get",
        "GET " .. server.url("/get"),
      },
    }

    cli.run { scratch .. "/cli.http" }

    assert.are.same({ "GET /get" }, sent(server))
  end)

  -- @scenario specs/behaviours/cli-run.feature: A request that never gets a reply is not counted as a failure
  it("stops waiting for a request that never gets a reply and ends with status OK", function()
    server = helper.start_server {
      ["GET /slow"] = { status = 200, hang = true },
    }
    scratch = cli.scratch {
      ["cli.http"] = { "### Slow", "GET " .. server.url("/slow") },
    }

    local result = cli.run({ scratch .. "/cli.http" }, nil, 40000)

    assert.are.same({ "GET /slow" }, sent(server))
    assert.is_truthy(result.stdout:match("Status: OK%s*$"))
  end)
end)
