-- End-to-end examples for request variables. A named request runs first against a loopback server, and the later request
-- sends a value read from the earlier request's response or request, so the server receives what the plugin substituted.
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP request variables", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  ---Runs every request in the file, in order, and waits for the queue to settle.
  local function run_all()
    kulala.run_all()
    helper.wait_for_settle()
  end

  -- @scenario specs/behaviours/http-request-variables.feature: A named response body path reads a value from an earlier response
  it("reads a value from the body of an earlier named response", function()
    server = helper.start_server {
      ["POST /login"] = {
        status = 200,
        body = '{"token": "abc"}',
        headers = { ["Content-Type"] = "application/json" },
      },
      ["POST /later"] = { status = 200, body = "{}" },
    }
    scratch = helper.open_http_file {
      "# @name login",
      "POST " .. server.url("/login"),
      "",
      "###",
      "POST " .. server.url("/later"),
      "Content-Type: application/json",
      "",
      '{"auth": "{{login.response.body.$.token}}"}',
    }
    run_all()

    assert.are.equal('{"auth": "abc"}', server.requests[2].body)
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A named request header reference reads a header that the request sent
  it("reads a request header that an earlier named request sent", function()
    server = helper.start_server {
      ["GET /login"] = { status = 200, body = "{}" },
      ["POST /later"] = { status = 200, body = "{}" },
    }
    scratch = helper.open_http_file {
      "# @name login",
      "GET " .. server.url("/login"),
      "X-Trace: t-9",
      "",
      "###",
      "POST " .. server.url("/later"),
      "Content-Type: text/plain",
      "",
      "{{login.request.headers.X-Trace}}",
    }
    run_all()

    assert.are.equal("t-9", server.requests[2].body)
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: Response header lookup ignores name case and uses the first value
  it("reads the first of two response headers whatever the case of the name", function()
    server = helper.start_server {
      ["GET /login"] = { status = 200, body = "{}", headers = { ["X-Rate"] = { "5", "6" } } },
      ["POST /later"] = { status = 200, body = "{}" },
    }
    scratch = helper.open_http_file {
      "# @name login",
      "GET " .. server.url("/login"),
      "",
      "###",
      "POST " .. server.url("/later"),
      "Content-Type: text/plain",
      "",
      "{{login.response.headers.x-rate}}",
    }
    run_all()

    assert.are.equal("5", server.requests[2].body)
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A cookie value is read from a named response
  it("reads a cookie that an earlier named response set", function()
    server = helper.start_server {
      ["GET /login"] = { status = 200, body = "{}", headers = { ["Set-Cookie"] = "sid=abc; Path=/" } },
      ["POST /later"] = { status = 200, body = "{}" },
    }
    scratch = helper.open_http_file {
      "# @name login",
      "GET " .. server.url("/login"),
      "",
      "###",
      "POST " .. server.url("/later"),
      "Content-Type: text/plain",
      "",
      "{{login.response.cookies.sid.value}}",
    }
    run_all()

    assert.are.equal("abc", server.requests[2].body)
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A reference to a request that has not been run is sent as text
  it("sends a reference to a request that has not been run as text", function()
    server = helper.start_server { ["POST /later"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file {
      "POST " .. server.url("/later"),
      "Content-Type: text/plain",
      "",
      "{{later.response.body.$.id}}",
    }
    helper.wait_for_settle()
    kulala.run()
    helper.wait_for_settle()

    assert.are.equal(1, #server.requests)
    assert.are.equal("{{later.response.body.$.id}}", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A whole response body reference gives the full body text
  it("sends the whole body of an earlier named response", function()
    server = helper.start_server {
      ["POST /login"] = { status = 200, body = '{"token": "abc"}' },
      ["POST /later"] = { status = 200, body = "{}" },
    }
    scratch = helper.open_http_file {
      "# @name login",
      "POST " .. server.url("/login"),
      "",
      "###",
      "POST " .. server.url("/later"),
      "Content-Type: text/plain",
      "",
      "{{login.response.body.*}}",
    }
    run_all()

    assert.are.equal('{"token": "abc"}', server.requests[2].body)
  end)
end)
