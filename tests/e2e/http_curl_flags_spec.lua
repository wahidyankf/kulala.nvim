-- End-to-end examples for the curl flags that options and tags add. Each test sends the request with the real curl to a
-- server that this spec starts, and asserts what the server received or what the plugin logged.
local CMD = require("kulala.cmd")
local GLOBALS = require("kulala.globals")
local helper = require("e2e.helper")
local kulala = require("kulala")
local support = require("e2e.http_support")

describe("end-to-end: HTTP curl flags", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/http-curl-flags.feature: Additional curl options are added to every request
  it("adds --compressed to both requests, so each carries an Accept-Encoding header", function()
    server =
      helper.start_server { ["GET /a"] = { status = 200, body = "a" }, ["GET /b"] = { status = 200, body = "b" } }
    helper.fresh_state { additional_curl_options = { "--compressed" } }
    scratch = support.open_named({
      "GET " .. server.url("/a"),
      "",
      "###",
      "GET " .. server.url("/b"),
    }, "request.http")
    local before = #require("kulala.db").global_data.responses
    kulala.run_all()
    helper.wait_for("both requests to reach the server", function()
      return #server.requests >= 2
    end)
    helper.wait_for_response(before)

    assert.are.equal(2, #server.requests)
    for _, request in ipairs(server.requests) do
      assert.is_not_nil(request.headers["accept-encoding"])
    end
  end)

  -- @scenario specs/behaviours/http-curl-flags.feature: A curl tag adds its flag to the request
  it("sends the body text=a b as the form body text=a+b through the curl-data-urlencode tag", function()
    server = helper.start_server { ["POST /form"] = { status = 200, body = "ok" } }
    scratch = support.run_file({
      "# @curl-data-urlencode",
      "POST " .. server.url("/form"),
      "",
      "text=a b",
    }).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("text=a+b", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-curl-flags.feature: Deprecated curl-global and grpc-global flags warn and are ignored
  it("sends the request without the deprecated curl-global flag and warns about it", function()
    server = helper.start_server { ["GET /g"] = { status = 200, body = "ok" } }
    local result = support.run_file { "# @curl-global-compressed", "GET " .. server.url("/g") }
    scratch = result.dir

    assert.are.equal(1, #server.requests)
    assert.is_nil(server.requests[1].headers["accept-encoding"])
    local warnings = vim.tbl_filter(function(notice)
      return notice.message:find("curl-global-", 1, true) ~= nil and notice.message:find("deprecated", 1, true) ~= nil
    end, result.notices)
    assert.are.equal(1, #warnings)
  end)

  -- @scenario specs/behaviours/http-curl-flags.feature: An accept chunked tag streams the response as chunks arrive
  it("shows the first chunk while the server still holds the last one", function()
    server = helper.start_server {
      ["GET /stream"] = { status = 200, body = "", chunks = { "first part\n", "last part\n" } },
    }
    scratch = support.open_named({
      "# @accept chunked",
      "GET " .. server.url("/stream"),
    }, "request.http")
    local function shows(text)
      return vim.fn.bufnr(GLOBALS.UI_ID) > 0 and helper.result_text():find(text, 1, true) ~= nil
    end

    kulala.run()
    helper.wait_for("the first chunk to be shown", function()
      return shows("first part")
    end)

    assert.are.equal("running", CMD.queue.status)
    assert.is_false(shows("last part"))

    server.release()
    helper.wait_for("the last chunk to be shown", function()
      return shows("last part")
    end)
    assert.are.equal(1, #server.requests)
  end)
end)
