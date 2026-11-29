-- End-to-end examples for the response tags that store a value in an environment variable. Each test sends the requests
-- with the real curl to a server that this spec starts, and checks the value that a later request sends back.
local helper = require("e2e.helper")
local support = require("e2e.http_support")

describe("end-to-end: HTTP response capture", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/http-response-capture.feature: An env-json-key tag stores a JSON response value in a named variable
  it("stores the token field of the JSON response in the token variable", function()
    server = helper.start_server {
      ["GET /login"] = {
        status = 200,
        body = '{"token": "abc123"}',
        headers = { ["Content-Type"] = "application/json" },
      },
      ["GET /me"] = { status = 200, body = "ok" },
    }
    scratch = support.open_named({
      "# @env-json-key token token",
      "GET " .. server.url("/login"),
      "",
      "###",
      "GET " .. server.url("/me"),
      "X-Echo: {{token}}",
    }, "request.http")
    local before = #require("kulala.db").global_data.responses
    require("kulala").run_all()
    helper.wait_for("both requests to reach the server", function()
      return #server.requests >= 2
    end)
    helper.wait_for_response(before)

    assert.are.equal("/me", server.requests[2].target)
    assert.are.equal("abc123", server.requests[2].headers["x-echo"])
  end)

  -- @scenario specs/behaviours/http-response-capture.feature: An env-header-key tag stores a header value and a failed lookup logs an error
  it("stores the X-Session header in the session variable", function()
    server = helper.start_server {
      ["GET /login"] = { status = 200, body = "ok", headers = { ["X-Session"] = "s-1" } },
      ["GET /me"] = { status = 200, body = "ok" },
    }
    scratch = support.open_named({
      "# @env-header-key session X-Session",
      "GET " .. server.url("/login"),
      "",
      "###",
      "GET " .. server.url("/me"),
      "X-Echo: {{session}}",
    }, "request.http")
    local before = #require("kulala.db").global_data.responses
    require("kulala").run_all()
    helper.wait_for("both requests to reach the server", function()
      return #server.requests >= 2
    end)
    helper.wait_for_response(before)

    assert.are.equal("s-1", server.requests[2].headers["x-echo"])
  end)

  -- @scenario specs/behaviours/http-response-capture.feature: An env-header-key tag stores a header value and a failed lookup logs an error
  it("logs an error when the response has no X-Session header", function()
    server = helper.start_server { ["GET /login"] = { status = 200, body = "ok" } }
    local result = support.run_file {
      "# @env-header-key session X-Session",
      "GET " .. server.url("/login"),
    }
    scratch = result.dir

    local errors = vim.tbl_filter(function(notice)
      return notice.message:find("Header not found", 1, true) ~= nil
    end, result.notices)
    assert.are.equal(1, #errors)
    assert.are.equal(vim.log.levels.ERROR, errors[1].level)
  end)
end)
