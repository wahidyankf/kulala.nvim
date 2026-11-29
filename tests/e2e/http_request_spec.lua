-- End-to-end examples. Each test runs a request through the plugin's public run API, so the real curl sends it to
-- a loopback server that this spec starts. A test asserts two things: what the plugin shows, and what the server
-- received.
local DB = require("kulala.db")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP requests", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/http-request-line.feature: Method and URL on the request line are sent as written
  it("sends a GET to the URL as written and shows the JSON response", function()
    server = helper.start_server {
      ["GET /users/7"] = {
        status = 200,
        headers = { ["Content-Type"] = "application/json" },
        body = '{"name": "ada"}',
      },
    }
    scratch = helper.open_http_file { "GET " .. server.url("/users/7") }
    local before = #DB.global_data.responses

    kulala.run()
    helper.wait_for_response(before)

    assert.are.equal(1, #server.requests)
    assert.are.equal("GET", server.requests[1].method)
    assert.are.equal("/users/7", server.requests[1].target)

    local response = DB.global_data.responses[#DB.global_data.responses]
    assert.are.equal(200, response.response_code)
    assert.is_not_nil(helper.result_text():find('"name": "ada"', 1, true))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Text after one blank line is sent as the request body
  it("sends a POST with a JSON body after one blank line and shows the created response", function()
    server = helper.start_server {
      ["POST /users"] = {
        status = 201,
        headers = { ["Content-Type"] = "application/json" },
        body = '{"id": 7}',
      },
    }
    scratch = helper.open_http_file {
      "POST " .. server.url("/users"),
      "Content-Type: application/json",
      "",
      '{"name": "kulala", "lang": "lua"}',
    }
    local before = #DB.global_data.responses

    kulala.run()
    helper.wait_for_response(before)

    assert.are.equal(1, #server.requests)
    local received = server.requests[1]
    assert.are.equal("POST", received.method)
    assert.are.equal("/users", received.target)
    assert.are.equal("application/json", received.headers["content-type"])
    assert.are.equal('{"name": "kulala", "lang": "lua"}', received.body)

    local response = DB.global_data.responses[#DB.global_data.responses]
    assert.are.equal(201, response.response_code)
    assert.is_not_nil(helper.result_text():find('"id": 7', 1, true))
  end)
end)
