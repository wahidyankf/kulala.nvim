-- End-to-end examples for specs/behaviours/script-filter-env.feature. Filters, directives and references work on the real
-- response of the loopback server: the real jq, the real shell commands, and the real environment and response files.
local GLOBALS = require("kulala.globals")
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

-- The jq process exits in a fast callback, where the logger writes to stdout and does not add the message to the message
-- history. The recorder sees every message the logger takes, whatever its channel.
local function logged(notices, text)
  ---@param n kulala.test.Notice
  return vim.iter(notices):find(function(n)
    return n.message:find(text, 1, true) ~= nil
  end) ~= nil
end

describe("end-to-end: jq filters, captured values and response references", function()
  local server, scratch

  before_each(function()
    S.fresh {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The jq directive replaces the response body with the filter output
  it("the jq directive replaces the response body with the filter output 1 and 2", function()
    server = S.start_server {
      ["GET /items"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"items":[1,2]}' },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = { "# @jq .items", "GET " .. server.url("/items") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local body = S.last_response().body
    assert.are.equal("[\n  1,\n  2\n]\n", body)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: Pressing F opens a JQ Filter line and Enter applies the typed filter
  it("pressing F opens a JQ Filter line, and Enter applies the typed .name filter", function()
    server = S.start_server {
      ["GET /user"] = {
        status = 200,
        headers = { ["Content-Type"] = "application/json" },
        body = '{"name":"Ada","age":36}',
      },
    }
    scratch = S.open_scratch({ ["api/request.http"] = { "GET " .. server.url("/user") } }, "api/request.http")

    kulala.run()
    S.wait_settled(1)
    local buf = vim.fn.bufnr(GLOBALS.UI_ID)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_feedkeys("F", "x", false)

    local filter_line
    for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if line == "JQ Filter: " then filter_line = i end
    end
    assert.is_truthy(filter_line, helper.result_text())

    vim.api.nvim_buf_set_lines(buf, filter_line - 1, filter_line, false, { "JQ Filter: .name" })
    vim.api.nvim_win_set_cursor(0, { filter_line, 0 })
    vim.api.nvim_feedkeys("\r", "x", false)

    assert.is_truthy(helper.result_text():find('"Ada"', 1, true), helper.result_text())
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A jq error logs Failed to filter with jq and keeps the body
  it("a jq filter that does not parse logs Failed to filter with jq and keeps the body", function()
    local notices = helper.record_log()
    server = S.start_server {
      ["GET /bad"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"a":1}' },
    }
    scratch =
      S.open_scratch({ ["api/request.http"] = { "# @jq .[", "GET " .. server.url("/bad") } }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_true(logged(notices, "Failed to filter with jq"), vim.inspect(notices))
    assert.are.equal('{"a":1}', S.last_response().body)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A jq filter on a non-JSON body logs a jq error instead of skipping silently
  it("a jq filter on a plain text body logs a jq error", function()
    local notices = helper.record_log()
    server =
      S.start_server { ["GET /text"] = { status = 200, headers = { ["Content-Type"] = "text/plain" }, body = "hello" } }
    scratch =
      S.open_scratch({ ["api/request.http"] = { "# @jq .name", "GET " .. server.url("/text") } }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_true(logged(notices, "Failed to filter with jq"), vim.inspect(notices))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The env-stdin-cmd directive sets a variable from the command output
  it("env-stdin-cmd UPPER with tr sets UPPER to ABC for the next request URL", function()
    server = S.start_server {
      ["GET /abc"] = { status = 200, body = "abc" },
      ["GET /ABC"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# @env-stdin-cmd UPPER tr a-z A-Z",
        "GET " .. server.url("/abc"),
        "",
        "###",
        "",
        "GET " .. server.url("/{{UPPER}}"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.are.equal("/ABC", server.requests[2].target)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A failed env-stdin-cmd still sets the variable from what its command printed
  it("a failed env-stdin-cmd still sets PART from the text its command printed", function()
    server = S.start_server {
      ["GET /first"] = { status = 200, body = "{}" },
      ["GET /partial"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# @env-stdin-cmd PART printf partial; exit 1",
        "GET " .. server.url("/first"),
        "",
        "###",
        "",
        "GET " .. server.url("/{{PART}}"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.are.equal("/partial", server.requests[2].target)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The stdin-cmd directive runs a command on the body and discards its output
  it("stdin-cmd writes the body to a file and leaves the body unchanged", function()
    local out = vim.fn.tempname() .. "-stdin.txt"
    server = S.start_server { ["GET /payload"] = { status = 200, body = "payload-90" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "# @stdin-cmd cat > " .. out, "GET " .. server.url("/payload") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal("payload-90", S.read(out))
    assert.are.equal("payload-90", S.last_response().body)
    vim.fn.delete(out)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The env-json-key directive sets a variable from a JSON response value
  it("env-json-key TOKEN data.token sets TOKEN to t1 for the next request URL", function()
    server = S.start_server {
      ["GET /login"] = {
        status = 200,
        headers = { ["Content-Type"] = "application/json" },
        body = '{"data":{"token":"t1"}}',
      },
      ["GET /t1"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# @env-json-key TOKEN data.token",
        "GET " .. server.url("/login"),
        "",
        "###",
        "",
        "GET " .. server.url("/{{TOKEN}}"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.are.equal("/t1", server.requests[2].target)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: Bad JSON for env-json-key logs JSON parsing failed
  it("env-json-key on a body that is not JSON logs JSON parsing failed", function()
    server = S.start_server { ["GET /plain"] = { status = 200, body = "not json" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "# @env-json-key TOKEN data.token", "GET " .. server.url("/plain") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_true(S.has_message("JSON parsing failed"), S.messages())
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The env-header-key directive sets a variable from a response header
  it("env-header-key SESSION X-Session sets SESSION to s9 for the next request URL", function()
    server = S.start_server {
      ["GET /login"] = { status = 200, headers = { ["X-Session"] = "s9" }, body = "{}" },
      ["GET /s9"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# @env-header-key SESSION X-Session",
        "GET " .. server.url("/login"),
        "",
        "###",
        "",
        "GET " .. server.url("/{{SESSION}}"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.are.equal("/s9", server.requests[2].target)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A missing header for env-header-key logs Header not found
  it("env-header-key on a response without X-Session logs Header not found", function()
    server = S.start_server { ["GET /login"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "# @env-header-key SESSION X-Session", "GET " .. server.url("/login") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_true(S.has_message("Header not found"), S.messages())
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A response header reference reads a header of a named earlier response
  it("a {{login.response.headers.X-Id}} reference is replaced by 5 in a later URL", function()
    server = S.start_server {
      ["POST /login"] = { status = 200, headers = { ["X-Id"] = "5" }, body = "{}" },
      ["GET /items/5"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# @name login",
        "POST " .. server.url("/login"),
        "",
        "###",
        "",
        "GET " .. server.url("/items/{{login.response.headers.X-Id}}"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.are.equal("/items/5", server.requests[2].target)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: Header names in response references ignore letter case
  it("a {{login.response.headers.x-id}} reference in lower case is also replaced by 5", function()
    server = S.start_server {
      ["POST /login"] = { status = 200, headers = { ["X-Id"] = "5" }, body = "{}" },
      ["GET /items/5"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# @name login",
        "POST " .. server.url("/login"),
        "",
        "###",
        "",
        "GET " .. server.url("/items/{{login.response.headers.x-id}}"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.are.equal("/items/5", server.requests[2].target)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A body reference reads a value from a named response JSON body
  it("a {{login.response.body.$.user.name}} reference is replaced by Ada in a later URL", function()
    server = S.start_server {
      ["POST /login"] = {
        status = 200,
        headers = { ["Content-Type"] = "application/json" },
        body = '{"user":{"name":"Ada"}}',
      },
      ["GET /hi/Ada"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# @name login",
        "POST " .. server.url("/login"),
        "",
        "###",
        "",
        "GET " .. server.url("/hi/{{login.response.body.$.user.name}}"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.are.equal("/hi/Ada", server.requests[2].target)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A cookie reference reads a cookie of a named earlier response
  it("a {{login.response.cookies.session.value}} reference is replaced by abc in a later URL", function()
    server = S.start_server {
      ["POST /login"] = { status = 200, headers = { ["Set-Cookie"] = "session=abc" }, body = "{}" },
      ["GET /cookie/abc"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# @name login",
        "POST " .. server.url("/login"),
        "",
        "###",
        "",
        "GET " .. server.url("/cookie/{{login.response.cookies.session.value}}"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.are.equal("/cookie/abc", server.requests[2].target)
  end)
end)
