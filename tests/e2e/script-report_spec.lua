-- End-to-end examples for specs/behaviours/script-report.feature. Each run is real: the real curl sends to the loopback
-- server, the real scripts run, and the test reads the report or the result header the plugin shows.
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: script output and summary in the run report", function()
  local server, scratch

  before_each(function()
    S.fresh {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  ---The setting as the plugin reads it: the words true and false become booleans, and the other words stay text.
  local function as_setting(word)
    if word == "true" then return true end
    if word == "false" then return false end
    return word
  end

  ---A request with a JavaScript pre-request script that prints hello, sent to the route. It runs and waits for the run.
  local function run_hello(route)
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", '  client.log("hello");', "%}", "", "GET " .. server.url(route) },
    }, "api/request.http")
    kulala.run()
    S.wait_settled(1)
  end

  -- @scenario specs/behaviours/script-report.feature: Pre- and post-request script output sit under --> and <-- markers
  it("pre-request output sits under the --> marker and post-request output under the <-- marker", function()
    server = S.start_server { ["GET /markers"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        "  -- lua",
        '  client.log("before");',
        "%}",
        "",
        "GET " .. server.url("/markers"),
        "",
        "> {%",
        "  -- lua",
        '  client.log("after");',
        "%}",
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local report = S.report_text()
    local marker_in = report:find("--> Pre-script:", 1, true)
    local before = report:find('"before"', 1, true)
    local marker_out = report:find("<-- Post-script:", 1, true)
    local after = report:find('"after"', 1, true)
    assert.is_truthy(marker_in and before and marker_out and after, report)
    assert.is_true(marker_in < before and before < marker_out and marker_out < after)
  end)

  local show_rows = {
    { setting = "true", outcome = "succeeds", route = "/ok", shown = true },
    { setting = "false", outcome = "succeeds", route = "/ok", shown = false },
    { setting = "on_error", outcome = "succeeds", route = "/ok", shown = false },
    { setting = "on_error", outcome = "fails", route = "/fail", shown = true },
  }
  for _, row in ipairs(show_rows) do
    -- @scenario specs/behaviours/script-report.feature: ui.report.show_script_output decides when script output is shown
    it(
      ("with show_script_output %s, output is %s when the request %s"):format(
        row.setting,
        row.shown and "shown" or "not shown",
        row.outcome
      ),
      function()
        S.fresh { ui = { report = { show_script_output = as_setting(row.setting) } } }
        server = S.start_server {
          ["GET /ok"] = { status = 200, body = "{}" },
          ["GET /fail"] = { status = 500, body = "{}" },
        }
        run_hello(row.route)

        local report = S.report_text()
        assert.are.equal(row.shown, report:find("hello", 1, true) ~= nil, report)
      end
    )
  end

  -- @scenario specs/behaviours/script-report.feature: ui.disable_script_print_output hides the notices printed by scripts
  it("with disable_script_print_output, no notice shows the text hi", function()
    S.fresh { ui = { disable_script_print_output = true } }
    server = S.start_server { ["GET /hi"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", '  client.log("hi");', "%}", "", "GET " .. server.url("/hi") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    for line in S.messages():gmatch("[^\n]+") do
      assert.are_not.equal("hi", line)
    end
    -- the text is still kept in the response, so the Script Output view shows it
    assert.are.equal("hi\n", S.last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-report.feature: Several JavaScript scripts in one phase show the output of each one, in order
  it("two JavaScript pre-request scripts in one phase show one before two", function()
    server = S.start_server { ["GET /two"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        '  client.log("one");',
        "%}",
        "< {%",
        '  client.log("two");',
        "%}",
        "",
        "GET " .. server.url("/two"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local output = S.last_response().script_pre_output
    local one = output:find("one", 1, true)
    local two = output:find("two", 1, true)
    assert.is_truthy(one and two, output)
    assert.is_true(one < two)
  end)

  -- @scenario specs/behaviours/script-report.feature: The report lists the responses of the latest run only
  it("after a run of three requests, a later run of one request lists one response in the report", function()
    server = S.start_server {
      ["GET /a"] = { status = 200, body = "{}" },
      ["GET /b"] = { status = 200, body = "{}" },
      ["GET /c"] = { status = 200, body = "{}" },
      ["GET /d"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "GET " .. server.url("/a"),
        "",
        "###",
        "",
        "GET " .. server.url("/b"),
        "",
        "###",
        "",
        "GET " .. server.url("/c"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(3)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    kulala.run()
    S.wait_settled(4)

    local report = S.report_text()
    local _, rows = report:gsub("http://127%.0%.0%.1:%d+/", "")
    assert.are.equal(1, rows, report)
    assert.is_truthy(report:find("/a", 1, true), report)
  end)

  -- @scenario specs/behaviours/script-report.feature: The report summary counts requests and asserts, in total and failed
  it("the summary counts 3 requests, 1 failed, and 4 asserts, 1 failed", function()
    S.fresh { halt_on_error = false }
    server = S.start_server {
      ["GET /first"] = { status = 200, body = "{}" },
      ["GET /second"] = { status = 500, body = "{}" },
      ["GET /third"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "GET " .. server.url("/first"),
        "",
        "> {%",
        "  assert.same(1, 1);",
        "  assert.same(2, 2);",
        "%}",
        "",
        "###",
        "",
        "GET " .. server.url("/second"),
        "",
        "> {%",
        "  assert.same(3, 3);",
        "  assert.same(4, 5);",
        "%}",
        "",
        "###",
        "",
        "GET " .. server.url("/third"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(3)

    local report = S.report_text()
    assert.is_truthy(report:find("Requests%s+3%s+2%s+1"), report)
    assert.is_truthy(report:find("Asserts%s+4%s+3%s+1"), report)
  end)

  -- @scenario specs/behaviours/script-report.feature: ui.report.show_summary set to false hides the Summary table
  it("with show_summary false, the report has no Summary table", function()
    S.fresh { ui = { report = { show_summary = false } } }
    server = S.start_server { ["GET /plain"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({ ["api/request.http"] = { "GET " .. server.url("/plain") } }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local report = S.report_text()
    assert.is_nil(report:find("Summary", 1, true), report)
  end)

  local env_rows = {
    { response = 200, asserts = "none", status = 200, assert = "-" },
    { response = 500, asserts = "none", status = 500, assert = "-" },
    { response = 200, asserts = "passing", status = 200, assert = "success" },
    { response = 200, asserts = "failing", status = 200, assert = "failed" },
  }
  for _, row in ipairs(env_rows) do
    -- @scenario specs/behaviours/script-report.feature: The summary line shows Env, Status and Assert as success, failed or a dash
    it(
      ("a request returning %d with %s asserts shows Status %d and Assert %s"):format(
        row.response,
        row.asserts,
        row.status,
        row.assert
      ),
      function()
        server = S.start_server { ["GET /line"] = { status = row.response, body = "{}" } }
        kulala.set_selected_env("dev")
        local post = {}
        if row.asserts == "passing" then post = { "  assert.same(1, 1);" } end
        if row.asserts == "failing" then post = { "  assert.same(1, 2);" } end
        local lines = { "GET " .. server.url("/line") }
        if #post > 0 then
          vim.list_extend(lines, { "", "> {%" })
          vim.list_extend(lines, post)
          lines[#lines + 1] = "%}"
        end
        scratch = S.open_scratch({ ["api/request.http"] = lines }, "api/request.http")

        kulala.run()
        S.wait_settled(1)

        local expected = ("Env: dev  Status: %d  Assert: %s"):format(row.status, row.assert)
        assert.is_truthy(helper.result_text():find(expected, 1, true), helper.result_text())
      end
    )
  end

  -- @scenario specs/behaviours/script-report.feature: A top-level show_request_summary setting hides the request summary
  it("with the top-level show_request_summary false, the request summary is hidden", function()
    S.fresh { show_request_summary = false }
    server = S.start_server { ["GET /summary"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({ ["api/request.http"] = { "GET " .. server.url("/summary") } }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_nil(helper.result_text():find("Request: 1/1", 1, true), helper.result_text())
  end)

  local asserts_rows = {
    { setting = "true", result = "passes", shown = true },
    { setting = "false", result = "fails", shown = false },
    { setting = "on_error", result = "passes", shown = false },
    { setting = "on_error", result = "fails", shown = true },
    { setting = "failed_only", result = "passes", shown = false },
    { setting = "failed_only", result = "fails", shown = true },
  }
  for _, row in ipairs(asserts_rows) do
    -- @scenario specs/behaviours/script-report.feature: ui.report.show_asserts_output decides when assert output is shown
    it(
      ("with show_asserts_output %s, the assert output is %s when the assert %s"):format(
        row.setting,
        row.shown and "shown" or "not shown",
        row.result
      ),
      function()
        S.fresh { ui = { report = { show_asserts_output = as_setting(row.setting) } } }
        server = S.start_server { ["GET /asserts"] = { status = 200, body = "{}" } }
        local compared = row.result == "passes" and "1, 1" or "1, 2"
        scratch = S.open_scratch({
          ["api/request.http"] = {
            "GET " .. server.url("/asserts"),
            "",
            "> {%",
            "  assert.same(" .. compared .. ");",
            "%}",
          },
        }, "api/request.http")

        kulala.run()
        S.wait_settled(1)

        local report = S.report_text()
        assert.are.equal(row.shown, report:find("Assertion ", 1, true) ~= nil, report)
      end
    )
  end

  -- @scenario specs/behaviours/script-report.feature: show_asserts_output on_error follows the request status, not the assert status
  it("with show_asserts_output on_error, a 500 request whose asserts pass still shows its assert output", function()
    S.fresh { ui = { report = { show_asserts_output = "on_error" } } }
    server = S.start_server { ["GET /server-error"] = { status = 500, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "GET " .. server.url("/server-error"), "", "> {%", "  assert.same(1, 1);", "%}" },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local report = S.report_text()
    assert.is_truthy(report:find("Assertion succeeded", 1, true), report)
  end)
end)
