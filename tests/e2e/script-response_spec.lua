-- End-to-end examples for specs/behaviours/script-response.feature. A post-request script reads the response that the real
-- curl received from the loopback server. The server sends the status, headers and body that each test names.
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: response object in post-request scripts", function()
  local server, scratch

  before_each(function()
    S.fresh {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  ---Sends one GET to the server route with a post-request JavaScript script, then waits for the run to settle.
  local function run_post(route, script)
    scratch = S.open_scratch({
      ["api/request.http"] = { "GET " .. server.url(route), "", "> {%", script, "%}" },
    }, "api/request.http")
    kulala.run()
    S.wait_settled(1)
    return S.last_response().script_post_output
  end

  -- @scenario specs/behaviours/script-response.feature: response.responseCode and response.status both give the HTTP status code
  it("response.responseCode and response.status both give 201", function()
    server = S.start_server { ["GET /created"] = { status = 201, body = "{}" } }

    local output = run_post("/created", "  client.log(response.responseCode);\n  client.log(response.status);")

    assert.are.equal("201\n201\n", output)
  end)

  local body_rows = {
    { body = '{"name":"Ada"}', script = "  client.log(response.body.name);", shown = "Ada\n" },
    { body = "hello", script = "  client.log(response.body);", shown = "hello\n" },
  }
  for _, row in ipairs(body_rows) do
    -- @scenario specs/behaviours/script-response.feature: response.body is a parsed object for JSON and the raw text otherwise
    it("a body of " .. row.body .. " is shown as " .. row.shown:gsub("\n", ""), function()
      server = S.start_server { ["GET /body"] = { status = 200, body = row.body } }

      assert.are.equal(row.shown, run_post("/body", row.script))
    end)
  end

  -- @scenario specs/behaviours/script-response.feature: response.headers.valueOf returns the first value or null
  it("response.headers.valueOf gives 5 for X-Rate and null for a header that is missing", function()
    server = S.start_server { ["GET /rate"] = { status = 200, headers = { ["X-Rate"] = "5" }, body = "{}" } }

    local output = run_post(
      "/rate",
      '  client.log(response.headers.valueOf("X-Rate"));\n  client.log(response.headers.valueOf("X-Missing"));'
    )

    assert.are.equal("5\nnull\n", output)
  end)

  -- @scenario specs/behaviours/script-response.feature: response.headers.valuesOf returns every value of a repeated header
  it("response.headers.valuesOf lists both values of a repeated Set-Cookie header", function()
    server = S.start_server {
      ["GET /cookies"] = { status = 200, headers = { { "Set-Cookie", "a=1" }, { "Set-Cookie", "b=2" } }, body = "{}" },
    }

    local output = run_post("/cookies", '  client.log(response.headers.valuesOf("Set-Cookie").value.join(" | "));')

    assert.are.equal("a=1 | b=2\n", output)
  end)

  -- @scenario specs/behaviours/script-response.feature: Header lookups in scripts are case-sensitive
  it("a header lookup is case-sensitive, so content-type gives null and Content-Type gives the value", function()
    server = S.start_server {
      ["GET /typed"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = "{}" },
    }

    local output = run_post(
      "/typed",
      '  client.log(response.headers.valueOf("content-type"));\n  client.log(response.headers.valueOf("Content-Type"));'
    )

    assert.are.equal("null\napplication/json\n", output)
  end)

  -- @scenario specs/behaviours/script-response.feature: A pre-request JavaScript script has no response or assert objects
  it("a pre-request JavaScript script sees undefined for response and assert", function()
    server = S.start_server { ["GET /pre"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        "  client.log(typeof response);",
        "  client.log(typeof assert);",
        "%}",
        "",
        "GET " .. server.url("/pre"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal("undefined\nundefined\n", S.last_response().script_pre_output)
  end)
end)
