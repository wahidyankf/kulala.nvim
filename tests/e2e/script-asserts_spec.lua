-- End-to-end examples for specs/behaviours/script-asserts.feature. Post-request scripts run for real, after the real curl
-- received the response from the loopback server. Each assert is checked through the run report that the plugin shows.
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: assertions and test suites in scripts", function()
  local server, scratch

  before_each(function()
    S.fresh {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  ---Sends one GET to the route with a post-request script, waits for the run to settle and returns the report.
  ---@param route string
  ---@param script string[] lines of the post-request script, after the opening "> {%" line
  ---@param status? string[] unused, kept for readability of the callers
  ---@return string
  local function run_post(route, script)
    local lines = { "GET " .. server.url(route), "", "> {%" }
    vim.list_extend(lines, script)
    lines[#lines + 1] = "%}"
    scratch = S.open_scratch({ ["api/request.http"] = lines }, "api/request.http")
    kulala.run()
    S.wait_settled(1)
    return S.report_text()
  end

  local json_body =
    { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"data":{"name":"Ada"}}' }

  -- @scenario specs/behaviours/script-asserts.feature: client.test groups its asserts under a suite heading in the report
  it("client.test shows a Login checks heading with its assert under it", function()
    server = S.start_server { ["GET /login"] = { status = 200, body = "{}" } }

    local report = run_post("/login", {
      '  client.test("Login checks", function () {',
      "    assert.same(response.responseCode, 200);",
      "  });",
    })

    assert.is_truthy(report:find("Login checks:", 1, true), report)
    assert.is_truthy(report:find("Assertion succeeded", 1, true), report)
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A JavaScript assert passes for any truthy value
  it("a JavaScript assert of the non-empty text passes", function()
    server = S.start_server { ["GET /text"] = { status = 200, body = "{}" } }

    local report = run_post("/text", { '  assert("text");' })

    assert.is_truthy(report:find("Assertion succeeded", 1, true), report)
    assert.is_nil(report:find("Assertion failed", 1, true), report)
  end)

  local lua_rows = {
    { value = "true", result = "succeeded" },
    { value = "1", result = "failed" },
    { value = '"yes"', result = "failed" },
  }
  for _, row in ipairs(lua_rows) do
    -- @scenario specs/behaviours/script-asserts.feature: A Lua assert passes only when its value is exactly true
    it("a Lua assert of " .. row.value .. " is reported as " .. row.result, function()
      server = S.start_server { ["GET /lua"] = { status = 200, body = "{}" } }

      local report = run_post("/lua", { "  -- lua", "  assert(" .. row.value .. ")" })

      assert.is_truthy(report:find("Assertion " .. row.result, 1, true), report)
    end)
  end

  -- @scenario specs/behaviours/script-asserts.feature: assert.same passes when the two values are equal and shows its message
  it("assert.same of 2 and 1 + 1 passes and shows the message sum", function()
    server = S.start_server { ["GET /sum"] = { status = 200, body = "{}" } }

    local report = run_post("/sum", { '  assert.same(2, 1 + 1, "sum");' })

    assert.is_truthy(report:find('sum: expected "2", got "2"', 1, true), report)
    local result = S.last_response().assert_output.results[1]
    assert.is_true(result.status)
    assert.are.equal('sum: expected "2", got "2"', result.message)
  end)

  local bool_rows = {
    { call = "assert.true(true)", result = "succeeded" },
    { call = "assert.true(1)", result = "failed" },
    { call = "assert.false(false)", result = "succeeded" },
    { call = "assert.false(0)", result = "failed" },
  }
  for _, row in ipairs(bool_rows) do
    -- @scenario specs/behaviours/script-asserts.feature: assert.true and assert.false need an exact boolean
    it("the JavaScript call " .. row.call .. " is reported as " .. row.result, function()
      server = S.start_server { ["GET /bool"] = { status = 200, body = "{}" } }

      local report = run_post("/bool", { "  " .. row.call .. ";" })

      assert.is_truthy(report:find("Assertion " .. row.result, 1, true), report)
    end)
  end

  local has_rows = {
    { substring = '"world"', result = "succeeded" },
    { substring = '"earth"', result = "failed" },
  }
  for _, row in ipairs(has_rows) do
    -- @scenario specs/behaviours/script-asserts.feature: assert.hasString checks that the text contains the substring
    it("assert.hasString of " .. row.substring .. " in hello world is reported as " .. row.result, function()
      server = S.start_server { ["GET /has"] = { status = 200, body = "hello world" } }

      local report = run_post("/has", { '  assert.hasString("hello world", ' .. row.substring .. ");" })

      assert.is_truthy(report:find("Assertion " .. row.result, 1, true), report)
    end)
  end

  local response_rows = {
    { expected = "200", result = "succeeded" },
    { expected = "404", result = "failed" },
  }
  for _, row in ipairs(response_rows) do
    -- @scenario specs/behaviours/script-asserts.feature: assert.responseHas checks one response field such as responseCode
    it("assert.responseHas responseCode " .. row.expected .. " is reported as " .. row.result, function()
      server = S.start_server { ["GET /code"] = { status = 200, body = "{}" } }

      local report = run_post("/code", { '  assert.responseHas("responseCode", ' .. row.expected .. ");" })

      assert.is_truthy(report:find("Assertion " .. row.result, 1, true), report)
    end)
  end

  local header_rows = {
    { expected = '"application/json"', result = "succeeded" },
    { expected = '"text/html"', result = "failed" },
  }
  for _, row in ipairs(header_rows) do
    -- @scenario specs/behaviours/script-asserts.feature: assert.headersHas checks one response header value
    it("assert.headersHas Content-Type " .. row.expected .. " is reported as " .. row.result, function()
      server = S.start_server {
        ["GET /typed"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = "{}" },
      }

      local report = run_post("/typed", { '  assert.headersHas("Content-Type", ' .. row.expected .. ");" })

      assert.is_truthy(report:find("Assertion " .. row.result, 1, true), report)
    end)
  end

  local body_rows = {
    { text = '"Ada"', result = "succeeded" },
    { text = '"Grace"', result = "failed" },
  }
  for _, row in ipairs(body_rows) do
    -- @scenario specs/behaviours/script-asserts.feature: assert.bodyHas checks that the body contains a text
    it("assert.bodyHas " .. row.text .. " on Welcome, Ada is reported as " .. row.result, function()
      server = S.start_server { ["GET /welcome"] = { status = 200, body = "Welcome, Ada" } }

      local report = run_post("/welcome", { "  assert.bodyHas(" .. row.text .. ");" })

      assert.is_truthy(report:find("Assertion " .. row.result, 1, true), report)
    end)
  end

  local json_rows = {
    { key = '"data.name"', result = "succeeded" },
    { key = '"data.age"', result = "failed" },
  }
  for _, row in ipairs(json_rows) do
    -- @scenario specs/behaviours/script-asserts.feature: assert.jsonHas checks a nested JSON key such as data.name
    it("assert.jsonHas " .. row.key .. " is reported as " .. row.result, function()
      server = S.start_server { ["GET /json"] = json_body }

      local report = run_post("/json", { "  assert.jsonHas(" .. row.key .. ', "Ada");' })

      assert.is_truthy(report:find("Assertion " .. row.result, 1, true), report)
    end)
  end

  -- @scenario specs/behaviours/script-asserts.feature: A failed assert shows its expected and actual values
  it("a failed assert.same of 200 and 404 shows 200 as expected and 404 as got", function()
    server = S.start_server { ["GET /fail"] = { status = 200, body = "{}" } }

    local report = run_post("/fail", { "  assert.same(200, 404);" })

    -- assert.same(value, expected): the first value is the one the response gave, the second is the expected one
    assert.is_truthy(report:find('Assertion failed: expected "404", got "200"', 1, true), report)
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A failed assert marks its request failed and halts the run
  it("a failing assert marks the first request failed, and the second request is not sent", function()
    server = S.start_server {
      ["GET /first"] = { status = 200, body = "{}" },
      ["GET /second"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "GET " .. server.url("/first"),
        "",
        "> {%",
        "  assert.same(1, 2);",
        "%}",
        "",
        "###",
        "",
        "GET " .. server.url("/second"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(1)
    helper.wait_for("the run to end", function()
      return require("kulala.cmd").queue.status ~= "running"
    end)

    assert.are.equal(1, #server.requests)
    assert.are.equal("/first", server.requests[1].target)
    assert.is_false(S.last_response().status)
  end)

  -- @scenario specs/behaviours/script-asserts.feature: Lua assert messages always show the expected and got values
  it("a Lua assert.same of 2 and 3 with the message sum shows expected, got and sum", function()
    server = S.start_server { ["GET /lua-same"] = { status = 200, body = "{}" } }

    local report = run_post("/lua-same", { "  -- lua", '  assert.same(2, 3, "sum")' })

    assert.is_truthy(report:find('sum: expected: "3", got: "2"', 1, true), report)
  end)

  -- @scenario specs/behaviours/script-asserts.feature: A long value in an assert message is shown whole in the failure message
  it("a 120-character actual value appears whole in the failure message", function()
    local long = string.rep("abcdefghij", 12)
    server = S.start_server { ["GET /long"] = { status = 200, body = "{}" } }

    local report = run_post("/long", { '  assert.same("' .. long .. '", "short");' })

    assert.is_truthy(report:find(long, 1, true), report)
    assert.is_nil(report:find(long:sub(1, 47) .. "...", 1, true), report)
  end)

  -- @scenario specs/behaviours/script-asserts.feature: An exception inside a client.test block is printed and the next suite still runs
  it("an exception in a client.test block is printed, and the next suite still runs and passes", function()
    server = S.start_server { ["GET /suites"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "GET " .. server.url("/suites"),
        "",
        "> {%",
        '  client.test("first", function () { throw new Error("boom"); });',
        '  client.test("second", function () { assert.true(true); });',
        "%}",
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_truthy(S.last_response().script_post_output:find("boom", 1, true), S.last_response().script_post_output)
    local report = S.report_text()
    assert.is_truthy(report:find("second:", 1, true), report)
    assert.is_truthy(report:find("Assertion succeeded", 1, true), report)
  end)
end)
