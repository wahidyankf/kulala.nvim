-- End-to-end examples for running a request and reading its result. Each request is sent by the real curl to a loopback
-- server, or to a closed port where a failure is the scenario, and the test reads what the plugin shows and logs.
local DB = require("kulala.db")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: running a request and reading its result", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    helper.restore_log()
    server, scratch = nil, nil
  end)

  ---Runs the request at the cursor and waits until its response is shown.
  local function run_and_show()
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for_response(before)
  end

  ---Runs the whole file and waits for the queue to settle.
  local function run_all()
    kulala.run_all()
    helper.wait_for_settle()
  end

  ---A port that nothing listens on, so a request to it fails with connection refused.
  local CLOSED = "https://localhost:9/fail"

  -- @scenario specs/behaviours/proto-request-run.feature: Verbose output shows the curl trace and the payload that was sent
  it("shows the curl trace and the payload that was sent in the verbose view", function()
    helper.fresh_state { ui = { default_view = "verbose" } }
    server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file {
      "POST " .. server.url("/echo"),
      "Content-Type: application/json",
      "",
      '{"name": "world"}',
    }
    run_and_show()

    local text = helper.result_text()
    assert.is_not_nil(text:find("> Payload:", 1, true), text)
    assert.is_not_nil(text:find('{"name": "world"}', 1, true), text)
    assert.is_not_nil(text:find("> POST /echo", 1, true), text)
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A request that times out shows the timeout in milliseconds
  it("shows the timeout in milliseconds when the server does not answer", function()
    helper.fresh_state { request_timeout = 1000 }
    server = helper.start_server { ["GET /slow"] = { status = 200, hang = true } }
    scratch = helper.open_http_file { "GET " .. server.url("/slow") }
    run_and_show()

    local response = DB.global_data.responses[#DB.global_data.responses]
    assert.is_not_nil(response.errors:find("Request timed out (1000 ms)", 1, true), response.errors)
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A failed request logs its URL and the line where it starts
  it("logs the URL of a failed request and the line where it starts", function()
    local notices = helper.record_log()
    scratch = helper.open_http_file((function()
      local lines = {}
      for i = 1, 11 do
        lines[i] = "# note " .. i
      end
      lines[12] = "GET " .. CLOSED
      return lines
    end)())
    vim.api.nvim_win_set_cursor(0, { 12, 0 })
    kulala.run()
    helper.wait_for_settle()

    ---@param n kulala.test.Notice
    local logged = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.ERROR
        and n.message:find("Errors in request " .. CLOSED .. " at line: 12", 1, true) ~= nil
    end)
    assert.is_not_nil(logged, "no error names the URL and line 12")
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A successful GET writes no error log
  it("a successful GET writes no error log", function()
    local notices = helper.record_log()
    vim.cmd("messages clear")
    server = helper.start_server { ["GET /ok"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file { "GET " .. server.url("/ok") }
    run_and_show()
    helper.wait_for_settle()

    assert.is_true(DB.global_data.responses[#DB.global_data.responses].status)
    ---@param n kulala.test.Notice
    local failed = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.ERROR and n.message:find("Errors in request", 1, true) ~= nil
    end)
    assert.is_nil(failed, "an error was logged for a request that succeeded")
    local printed = vim.api.nvim_exec2("messages", { output = true }).output
    assert.is_nil(printed:find("Errors in request", 1, true), printed)
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: halt_on_error decides whether the requests after a failure still run
  for _, row in ipairs {
    { halt = true, result = "the second request is not sent" },
    { halt = false, result = "the second request is sent and its response is shown" },
  } do
    it("halt_on_error " .. tostring(row.halt) .. ": " .. row.result, function()
      helper.fresh_state { halt_on_error = row.halt }
      server = helper.start_server { ["GET /second"] = { status = 200, body = "second-body" } }
      scratch = helper.open_http_file {
        "GET " .. CLOSED,
        "",
        "###",
        "GET " .. server.url("/second"),
      }
      run_all()

      if row.halt then
        assert.are.equal(0, #server.requests)
      else
        assert.are.equal(1, #server.requests)
        assert.is_not_nil(helper.result_text():find("second-body", 1, true))
      end
    end)
  end

  -- @scenario specs/behaviours/proto-request-run.feature: A status of 400 or higher marks the response as failed
  for _, row in ipairs {
    { status = 399, marking = "successful", ok = true },
    { status = 400, marking = "failed", ok = false },
  } do
    it("marks a response with status " .. row.status .. " as " .. row.marking, function()
      server = helper.start_server { ["GET /check"] = { status = row.status, body = "{}" } }
      scratch = helper.open_http_file { "GET " .. server.url("/check") }
      run_and_show()

      local response = DB.global_data.responses[#DB.global_data.responses]
      assert.are.equal(row.status, response.response_code)
      assert.are.equal(row.ok, response.status)
    end)
  end

  -- @scenario specs/behaviours/proto-request-run.feature: A response body over the size limit shows a notice and the file path
  it("shows a notice and the file path when the body is over the size limit", function()
    helper.fresh_state { ui = { max_response_size = 1024 } }
    server = helper.start_server { ["GET /big"] = { status = 200, body = string.rep("x", 4096) } }
    scratch = helper.open_http_file { "GET " .. server.url("/big") }
    run_and_show()

    local text = helper.result_text()
    assert.is_not_nil(text:find("The size of response is >", 1, true), text)
    local path = text:match("Path to response: (%S+)")
    assert.is_not_nil(path, text)
    assert.are.equal(1, vim.fn.filereadable(path))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: An empty response body shows a hint to check the verbose output
  it("shows the verbose hint when the server answers with an empty body", function()
    server = helper.start_server { ["GET /empty"] = { status = 200, body = "" } }
    scratch = helper.open_http_file { "GET " .. server.url("/empty") }
    run_and_show()

    assert.is_not_nil(helper.result_text():find("No response body (check Verbose output)", 1, true))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: Chunked response lines appear in the buffer as they arrive
  it("shows the first chunk before the last chunk arrives", function()
    server = helper.start_server {
      ["GET /stream"] = {
        status = 200,
        headers = { ["Content-Type"] = "text/plain" },
        chunks = { "first-chunk\n", "middle-chunk\n", "last-chunk\n" },
      },
    }
    scratch = helper.open_http_file { "# @accept chunked", "GET " .. server.url("/stream") }
    local before = #DB.global_data.responses
    kulala.run()

    local function shown(text)
      return pcall(function()
        return helper.result_text():find(text, 1, true) ~= nil
      end) and helper.result_text():find(text, 1, true) ~= nil
    end
    helper.wait_for("the first chunk to be shown", function()
      return #DB.global_data.responses > before and shown("first-chunk")
    end)
    assert.is_false(shown("last-chunk"))

    server.release()
    helper.wait_for_settle()
    assert.is_not_nil(helper.result_text():find("last-chunk", 1, true))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A before_request script that returns false stops the request from being sent
  it("sends nothing and shows no response when before_request returns false", function()
    helper.fresh_state {
      before_request = function()
        return false
      end,
    }
    server = helper.start_server { ["GET /check"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file { "GET " .. server.url("/check") }
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for_settle()

    assert.are.equal(0, #server.requests)
    assert.are.equal(before, #DB.global_data.responses)
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A request that cannot be parsed logs a warning
  it("logs a warning when the request line cannot be parsed", function()
    local notices = helper.record_log()
    scratch = helper.open_http_file { "GET" }
    kulala.run()
    helper.wait_for_settle()

    ---@param n kulala.test.Notice
    local warned = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.WARN and n.message:find("could not be parsed", 1, true) ~= nil
    end)
    assert.is_not_nil(warned, "no warning says the request could not be parsed")
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: Running on a line that holds no request logs an error
  it("logs an error and sends nothing when the cursor is outside every request", function()
    local notices = helper.record_log()
    server = helper.start_server { ["GET /check"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file { "# a note outside every request", "", "", "###", "GET " .. server.url("/check") }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    kulala.run()
    helper.wait_for_settle()

    ---@param n kulala.test.Notice
    local failed = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.ERROR and n.message:find("No request found at current line", 1, true) ~= nil
    end)
    assert.is_not_nil(failed, "no error says no request was found at the cursor")
    assert.are.equal(0, #server.requests)
  end)
end)
