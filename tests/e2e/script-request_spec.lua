-- End-to-end examples for specs/behaviours/script-request.feature. The request object is the real one: a script reads or
-- edits the request that the real curl sends to the loopback server, and the test compares what the server received.
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")
local percent_decode = require("kulala.utils.uri").decode

describe("end-to-end: request object in pre-request and post-request scripts", function()
  local server, scratch

  before_each(function()
    S.fresh {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/script-request.feature: request.skip cancels the request before it is sent
  it("request.skip in a pre-request script sends nothing and shows no response", function()
    server = S.start_server { ["GET /skipped"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", "  request.skip();", "%}", "", "GET " .. server.url("/skipped") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(0)

    assert.are.equal(0, #server.requests)
    assert.are.equal(0, #S.responses())
  end)

  -- @scenario specs/behaviours/script-request.feature: request.replay sends the same request again
  it("request.replay in a post-request script sends the same request a second time", function()
    server = S.start_server { ["GET /again"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "GET " .. server.url("/again"),
        "",
        "> {%",
        "  if (request.iteration() == 1) request.replay();",
        "%}",
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(2)

    assert.are.equal(2, #server.requests)
    assert.are.equal("/again", server.requests[1].target)
    assert.are.equal("/again", server.requests[2].target)
  end)

  -- @scenario specs/behaviours/script-request.feature: request.iteration gives the replay count starting at 1
  it("request.iteration logs 1 on the first run and 2 on the replay", function()
    server = S.start_server { ["GET /again"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "GET " .. server.url("/again"),
        "",
        "> {%",
        "  client.log(request.iteration());",
        "  if (request.iteration() == 1) request.replay();",
        "%}",
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(2)

    assert.are.equal("1\n", S.responses()[1].script_post_output)
    assert.are.equal("2\n", S.responses()[2].script_post_output)
  end)

  -- @scenario specs/behaviours/script-request.feature: A request variable set by one request is not visible to the next request
  it("a request variable set by one request leaves {{id}} unchanged in the next request URL", function()
    server = S.start_server {
      ["GET /items/1"] = { status = 200, body = "{}" },
      ["GET /items/{{id}}"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        '  request.variables.set("id", "7");',
        "%}",
        "GET " .. server.url("/items/1"),
        "",
        "###",
        "",
        "GET " .. server.url("/items/{{id}}"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.are.equal(2, #server.requests)
    assert.are.equal("/items/{{id}}", percent_decode(server.requests[2].target))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.variables get and set accept dotted paths in JavaScript
  it("request.variables set and get accept the dotted path user.id", function()
    server = S.start_server { ["GET /user"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        '  request.variables.set("user.id", 5);',
        '  client.log(request.variables.get("user.id"));',
        "%}",
        "",
        "GET " .. server.url("/user"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal("5\n", S.last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-request.feature: request.environment.get returns the variable value or null
  it("request.environment.get returns the variable value, or null for a name that is not defined", function()
    server = S.start_server { ["GET /env"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/http-client.env.json"] = { vim.json.encode { dev = { base_url = "https://api.example.test" } } },
      ["api/request.http"] = {
        "< {%",
        '  client.log(request.environment.get("base_url"));',
        '  client.log(request.environment.get("missing"));',
        "%}",
        "",
        "GET " .. server.url("/env"),
      },
    }, "api/request.http")
    kulala.set_selected_env("dev")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal("https://api.example.test\nnull\n", S.last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-request.feature: request.body.getRaw returns the body with its {{names}} left in place
  it("request.body.getRaw returns the body with {{userId}} left in place", function()
    server = S.start_server { ["POST /users"] = { status = 201, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        "  client.log(request.body.getRaw());",
        "%}",
        "",
        "POST " .. server.url("/users"),
        "Content-Type: application/json",
        "",
        '{"id": "{{userId}}"}',
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal('{"id": "{{userId}}"}\n', S.last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-request.feature: request.body.tryGetSubstituted fills in the variable values
  it("request.body.tryGetSubstituted fills in userId with 42", function()
    server = S.start_server { ["POST /users"] = { status = 201, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "@userId = 42",
        "",
        "< {%",
        "  client.log(request.body.tryGetSubstituted());",
        "%}",
        "",
        "POST " .. server.url("/users"),
        "Content-Type: application/json",
        "",
        '{"id": "{{userId}}"}',
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_truthy(
      S.last_response().script_pre_output:find('{"id": "42"}', 1, true),
      S.last_response().script_pre_output
    )
  end)

  -- @scenario specs/behaviours/script-request.feature: request.body.getComputed returns the body exactly as curl sends it
  it("request.body.getComputed returns the body text that the server received", function()
    server = S.start_server { ["POST /users"] = { status = 201, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "@userId = 42",
        "",
        "< {%",
        "  client.log(request.body.getComputed());",
        "%}",
        "",
        "POST " .. server.url("/users"),
        "Content-Type: application/json",
        "",
        '{"id": "{{userId}}"}',
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local logged = S.last_response().script_pre_output:gsub("\n$", "")
    assert.are.equal(server.requests[1].body, logged)
    assert.are.equal('{"id": "42"}', logged)
  end)

  -- @scenario specs/behaviours/script-request.feature: request.headers findByName and all return header names and values
  it("request.headers finds X-Id by name and lists Accept and X-Id", function()
    server = S.start_server { ["GET /headers"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        '  client.log(request.headers.findByName("X-Id").tryGetSubstituted());',
        '  client.log(request.headers.all().map((h) => h.name() + ":" + h.tryGetSubstituted()).join(" "));',
        "%}",
        "",
        "GET " .. server.url("/headers"),
        "Accept: application/json",
        "X-Id: 9",
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local output = S.last_response().script_pre_output
    assert.is_truthy(output:find("9\n", 1, true), output)
    assert.is_truthy(output:find("Accept:application/json", 1, true), output)
    assert.is_truthy(output:find("X-Id:9", 1, true), output)
  end)

  -- @scenario specs/behaviours/script-request.feature: request.url shows the URL before and after its variables are filled in
  it("request.url shows the URL with {{base}} and {{id}} before filling in, and the filled URL after", function()
    server = S.start_server { ["GET /users/7"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "@base = " .. server.url(""),
        "@id = 7",
        "",
        "< {%",
        "  client.log(request.url.getRaw());",
        "  client.log(request.url.tryGetSubstituted());",
        "%}",
        "",
        "GET {{base}}/users/{{id}}",
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal("{{base}}/users/{{id}}\n" .. server.url("/users/7") .. "\n", S.last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-request.feature: request.method() returns the HTTP method of the request
  it("request.method() logs POST for a POST request", function()
    server = S.start_server { ["POST /users"] = { status = 201, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        "  client.log(request.method());",
        "%}",
        "",
        "POST " .. server.url("/users"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal("POST\n", S.last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-request.feature: Lua edits to the raw URL, body and headers change what is sent
  it("Lua edits to the raw URL, body and headers change what the server receives", function()
    server = S.start_server { ["POST /v2/users"] = { status = 201, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        "  -- lua",
        '  request.url_raw = "' .. server.url("/v2/users") .. '"',
        '  request.body_raw = "{}"',
        '  request.headers_raw["X-Mode"] = "edited"',
        "%}",
        "POST " .. server.url("/v1/users"),
        "X-Mode: original",
        "Content-Type: application/json",
        "",
        '{"id": 1}',
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local received = server.requests[1]
    assert.are.equal("/v2/users", received.target)
    assert.are.equal("{}", received.body)
    assert.are.equal("edited", received.headers["x-mode"])
  end)

  -- @scenario specs/behaviours/script-request.feature: A skip in a post-request script does not stop the request from being sent
  it("request.skip in a post-request script leaves the request sent and its response shown", function()
    server = S.start_server { ["GET /ok"] = { status = 200, body = '{"ok": true}' } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "GET " .. server.url("/ok"), "", "> {%", "  request.skip();", "%}" },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal(1, #server.requests)
    assert.is_truthy(helper.result_text():find('"ok"', 1, true))
  end)

  -- @scenario specs/behaviours/script-request.feature: A skipped request logs a warning that names the line where the request starts
  it("a skipped request logs a warning that names the line where the request starts", function()
    server = S.start_server { ["GET /skipped"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# first",
        "",
        "###",
        "< {%",
        "  request.skip();",
        "%}",
        "",
        "GET " .. server.url("/skipped"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(0)

    assert.is_true(S.has_message("Request at line: 4 is skipped"), S.messages())
  end)
end)
