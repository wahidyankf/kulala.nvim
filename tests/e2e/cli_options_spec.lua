-- End-to-end examples for the options of kulala_cli. Each test runs lua/cli/kulala_cli.lua as its own Neovim process with
-- the options a user types, and checks what the real loopback server received and what the process printed.
-- The examples use plain HTTP to 127.0.0.1, because the loopback server does not speak TLS; a feature step that names
-- https://<host> uses http://{{host}} here, and the host variable names the loopback address.
local cli = require("e2e.cli_helper")
local helper = require("e2e.helper")

-- How many times the plain text holds the given text.
local function count(text, plain)
  local n, from = 0, 1
  while true do
    local _, last = text:find(plain, from, true)
    if not last then return n end
    n, from = n + 1, last + 1
  end
end

local function sent(server)
  return vim.tbl_map(
    ---@param request kulala.test.ReceivedRequest
    function(request)
      return request.method .. " " .. request.target
    end,
    server.requests
  )
end

describe("end-to-end: CLI options", function()
  local server, scratch

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/cli-options.feature: The environment option selects the variables of the named environment
  it("sends the request to the host of the environment named by the environment option", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    scratch = cli.scratch {
      ["http-client.env.json"] = {
        '{"dev": {"host": "127.0.0.1:1"}, "prod": {"host": "127.0.0.1:' .. server.port .. '"}}',
      },
      ["cli.http"] = { "### Status", "GET http://{{host}}/status" },
    }

    cli.run { scratch .. "/cli.http", "-e", "prod" }

    assert.are.same({ "GET /status" }, sent(server))
  end)

  -- @scenario specs/behaviours/cli-options.feature: The view option shows the chosen part of each response
  it("prints the response headers and not the response body for the headers view", function()
    server = helper.start_server {
      ["POST /echo"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "zzbody" },
    }
    scratch = cli.scratch { ["cli.http"] = { "### Echo", "POST " .. server.url("/echo") } }

    local result = cli.run { scratch .. "/cli.http", "-v", "headers" }

    assert.is_truthy(result.stdout:find("X-Trace", 1, true))
    assert.is_truthy(result.stdout:find("42", 1, true))
    assert.is_nil(result.stdout:find("zzbody", 1, true))
  end)

  -- @scenario specs/behaviours/cli-options.feature: The report view prints one request table and one summary after the last request
  it("prints one request table and one summary after the result of the last request", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "{}" },
      ["GET /two"] = { status = 200, body = "{}" },
      ["GET /three"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = {
        "### One",
        "GET " .. server.url("/one"),
        "",
        "### Two",
        "GET " .. server.url("/two"),
        "",
        "### Three",
        "GET " .. server.url("/three"),
      },
    }

    local result = cli.run { scratch .. "/cli.http", "-v", "report" }
    local text = result.stdout

    assert.are.equal(1, count(text, "Summary"))
    assert.are.equal(1, count(text, "Line"))
    for _, route in ipairs { "/one", "/two", "/three" } do
      assert.are.equal(1, count(text, route))
    end
    assert.is_true(text:find("Summary", 1, true) > text:find("/three", 1, true))
  end)

  -- @scenario specs/behaviours/cli-options.feature: A name=value option replaces that variable and a pair without a value is ignored
  it("replaces the host variable with the name=value option and ignores the pair without a value", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    scratch = cli.scratch { ["cli.http"] = { "### Status", "GET http://{{host}}/status" } }

    cli.run { scratch .. "/cli.http", "-s", "host=127.0.0.1:" .. server.port, "token" }

    assert.are.same({ "GET /status" }, sent(server))
  end)

  -- @scenario specs/behaviours/cli-options.feature: Prompt and secret variables are not asked for and take values from options or environment
  it("sends a prompt variable from the environment and a secret from the option without asking", function()
    server = helper.start_server {
      ["GET /status"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["http-client.env.json"] = { '{"dev": {"user": "ann"}}' },
      ["cli.http"] = {
        "### Prompted",
        "# @prompt user",
        "# @secret token",
        "GET http://127.0.0.1:" .. server.port .. "/status",
        "X-Token: {{token}}",
        "X-User: {{user}}",
      },
    }

    local result = cli.run { scratch .. "/cli.http", "-e", "dev", "-s", "token=s3cret" }

    assert.are.same({ "GET /status" }, sent(server))
    assert.are.equal("s3cret", server.requests[1].headers["x-token"])
    assert.are.equal("ann", server.requests[1].headers["x-user"])
    assert.are.equal(0, result.code)
  end)

  -- @scenario specs/behaviours/cli-options.feature: The halt option stops the run after the first failed request
  it("stops the run after the failed second request when the halt option is given", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "{}" },
      ["GET /two"] = { status = 500, body = "{}" },
      ["GET /three"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = {
        "### One",
        "GET " .. server.url("/one"),
        "",
        "### Two",
        "GET " .. server.url("/two"),
        "",
        "### Three",
        "GET " .. server.url("/three"),
      },
    }

    local result = cli.run { scratch .. "/cli.http", "--halt" }

    assert.are.same({ "GET /one", "GET /two" }, sent(server))
    assert.are.equal(1, result.code)
  end)

  -- @scenario specs/behaviours/cli-options.feature: The mono option prints output without colour codes
  it("prints no colour escape codes with the mono option", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    scratch = cli.scratch { ["cli.http"] = { "### Status", "GET " .. server.url("/status") } }

    local result = cli.run { scratch .. "/cli.http", "-m" }

    assert.is_nil(result.raw:find("\27", 1, true))
    assert.is_truthy(result.stdout:find("Status: OK", 1, true))
  end)

  -- @scenario specs/behaviours/cli-options.feature: Without the mono option headers and results use the colours of the theme
  it("prints colour escape codes around the status line without the mono option", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    scratch = cli.scratch { ["cli.http"] = { "### Status", "GET " .. server.url("/status") } }

    local result = cli.run { scratch .. "/cli.http" }

    assert.is_truthy(result.raw:match("\27%[[%d;]*m[^\n]*Status: OK"))
  end)

  -- @scenario specs/behaviours/cli-options.feature: Each finished response prints a star and the run prints dots while it waits
  it("prints dots while the first request waits and one star for each finished response", function()
    server = helper.start_server {
      ["GET /slow"] = { status = 200, body = "slow", delay_ms = 1000 },
      ["GET /fast"] = { status = 200, body = "fast" },
    }
    scratch = cli.scratch {
      ["cli.http"] = { "### Slow", "GET " .. server.url("/slow"), "", "### Fast", "GET " .. server.url("/fast") },
    }

    local result = cli.run { scratch .. "/cli.http" }
    local text = result.stdout

    local _, stars = text:gsub("%*", "")
    assert.are.equal(2, stars)
    assert.is_truthy(text:find(".", 1, true) and text:find(".", 1, true) < text:find("*", 1, true))
  end)

  -- @scenario specs/behaviours/cli-options.feature: The help option prints the usage text and exits with status 0
  it("prints the usage text and exits with status 0 for the help option", function()
    local result = cli.run { "-h" }

    assert.are.equal(0, result.code)
    assert.is_truthy(result.text:find("Usage:", 1, true))
  end)

  -- @scenario specs/behaviours/cli-options.feature: A bad option value prints the usage to the error output and exits with status 1
  it("prints the usage to the error output and exits with status 1 for a view that does not exist", function()
    scratch = cli.scratch { ["cli.http"] = { "### A", "GET http://127.0.0.1:1/a" } }

    local result = cli.run { scratch .. "/cli.http", "-v", "fancy" }

    assert.are.equal(1, result.code)
    assert.is_truthy(result.stderr:find("Usage:", 1, true))
    assert.is_truthy(result.stderr:find("'-v'", 1, true))
    assert.is_truthy(result.stderr:find("'headers_body'", 1, true))
  end)

  -- @scenario specs/behaviours/cli-options.feature: Without options the run uses the default for each setting
  it("uses the dev environment when no environment option is given", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    scratch = cli.scratch {
      ["http-client.env.json"] = {
        '{"dev": {"host": "127.0.0.1:' .. server.port .. '"}, "prod": {"host": "127.0.0.1:1"}}',
      },
      ["cli.http"] = { "### Status", "GET http://{{host}}/status" },
    }

    cli.run { scratch .. "/cli.http" }

    assert.are.same({ "GET /status" }, sent(server))
  end)

  -- @scenario specs/behaviours/cli-options.feature: Without options the run uses the default for each setting
  it("keeps sending the requests after a failed one when no halt option is given", function()
    server = helper.start_server {
      ["GET /one"] = { status = 500, body = "{}" },
      ["GET /two"] = { status = 200, body = "{}" },
      ["GET /three"] = { status = 200, body = "{}" },
    }
    scratch = cli.scratch {
      ["cli.http"] = {
        "### One",
        "GET " .. server.url("/one"),
        "",
        "### Two",
        "GET " .. server.url("/two"),
        "",
        "### Three",
        "GET " .. server.url("/three"),
      },
    }

    cli.run { scratch .. "/cli.http" }

    assert.are.same({ "GET /one", "GET /two", "GET /three" }, sent(server))
  end)

  -- @scenario specs/behaviours/cli-options.feature: Without options the run uses the default for each setting
  it("prints the response body by default", function()
    server =
      helper.start_server { ["GET /status"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "zzbody" } }
    scratch = cli.scratch { ["cli.http"] = { "### Status", "GET " .. server.url("/status") } }

    local result = cli.run { scratch .. "/cli.http" }

    assert.is_truthy(result.stdout:find("zzbody", 1, true))
  end)
end)
