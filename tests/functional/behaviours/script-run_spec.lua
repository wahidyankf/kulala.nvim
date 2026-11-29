---@diagnostic disable: undefined-field, redefined-local
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local kulala = require("kulala")

local h = require("test_helper")

-- Real temp files and real script processes: node runs the request scripts, and the curl command is the stubbed one.
local function last_response()
  return DB.global_data.responses[#DB.global_data.responses]
end

local function new_dir(name)
  local dir = vim.fn.tempname() .. "-" .. name
  vim.fn.mkdir(dir .. "/api", "p")
  return dir
end

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

describe("run status, replay, halting and request failures, integration", function()
  local curl, system, output, dir, saved_options

  -- The request file must exist on disk, or the plugin takes the working directory as the request folder.
  local function request_buf(lines, path)
    write_lines(path, lines)
    h.create_buf(lines, path)
  end

  local function run_and_wait(n)
    DB.set_current_buffer()
    kulala.run()
    vim.wait(5000, function()
      return #DB.global_data.responses >= n and curl.requests_no >= n
    end, 10)
  end

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
    DB.global_data.responses = {}
    dir = new_dir("script-run")
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/script-run.feature: Replay sends the last request again from any buffer
  it("replay sends the last request again after the editor moves to a different buffer", function()
    request_buf({ "GET http://localhost:3001/request_1" }, dir .. "/api/test.http")
    run_and_wait(1)

    h.delete_all_bufs()
    kulala.replay()
    vim.wait(5000, function()
      return curl.requests_no >= 2
    end, 10)

    assert.equal(2, curl.requests_no)
    assert.equal("http://localhost:3001/request_1", curl.requests[2])
  end)

  -- @scenario specs/behaviours/script-run.feature: An HTTP status of 400 or more marks the request as failed
  -- @scenario specs/behaviours/proto-request-run.feature: A status of 400 or higher marks the response as failed
  it("an HTTP status of 399 is reported as successful", function()
    curl.stub { ["*"] = { stats = '{"response_code": 399}' } }
    request_buf({ "GET http://localhost:3001/status" }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_true(last_response().status)
  end)

  -- @scenario specs/behaviours/script-run.feature: An HTTP status of 400 or more marks the request as failed
  -- @scenario specs/behaviours/proto-request-run.feature: A status of 400 or higher marks the response as failed
  it("an HTTP status of 400 is reported as failed", function()
    curl.stub { ["*"] = { stats = '{"response_code": 400}' } }
    request_buf({ "GET http://localhost:3001/status" }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_false(last_response().status)
  end)

  -- @scenario specs/behaviours/script-run.feature: An HTTP status of 400 or more marks the request as failed
  it("an HTTP status of 500 is reported as failed", function()
    curl.stub { ["*"] = { stats = '{"response_code": 500}' } }
    request_buf({ "GET http://localhost:3001/status" }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_false(last_response().status)
  end)

  -- @scenario specs/behaviours/script-run.feature: halt_on_error on by default stops the run at the first failed request
  -- @scenario specs/behaviours/editor-config-requests.feature: halt_on_error stops a request sequence at the first failure
  it("with halt_on_error at its default the third request is not sent after the second fails", function()
    curl.stub {
      ["http://localhost:3001/two"] = { stats = '{"response_code": 500}' },
    }
    request_buf({
      "GET http://localhost:3001/one",
      "###",
      "GET http://localhost:3001/two",
      "###",
      "GET http://localhost:3001/three",
    }, dir .. "/api/test.http")

    DB.set_current_buffer()
    kulala.run_all()
    vim.wait(5000, function()
      return curl.requests_no >= 2
    end, 10)
    vim.wait(200)

    assert.equal(2, curl.requests_no)
    assert.is_false(vim.tbl_contains(curl.requests, "http://localhost:3001/three"))
  end)

  -- @scenario specs/behaviours/script-run.feature: halt_on_error set to false runs the remaining requests after a failure
  it("with halt_on_error false the third request is sent after the second fails", function()
    CONFIG.set { halt_on_error = false }
    curl.stub {
      ["http://localhost:3001/two"] = { stats = '{"response_code": 500}' },
    }
    request_buf({
      "GET http://localhost:3001/one",
      "###",
      "GET http://localhost:3001/two",
      "###",
      "GET http://localhost:3001/three",
    }, dir .. "/api/test.http")

    DB.set_current_buffer()
    kulala.run_all()
    vim.wait(5000, function()
      return curl.requests_no >= 3
    end, 10)

    assert.equal(3, curl.requests_no)
    assert.equal("http://localhost:3001/three", curl.requests[3])
  end)

  -- @scenario specs/behaviours/script-run.feature: A timeout reports that the request timed out and exits with status 124
  -- @scenario specs/behaviours/editor-config-requests.feature: request_timeout ends a request that runs past the limit
  -- @scenario specs/behaviours/proto-request-run.feature: A request that times out shows the timeout in milliseconds
  it("a request that outlives its timeout reports the timeout and ends with status 124", function()
    -- a real process stands in for the slow server: it sleeps for two seconds, and the timeout is 500 milliseconds
    local slow = dir .. "/slow-curl"
    write_lines(slow, { "#!/bin/sh", "sleep 2" })
    vim.fn.setfperm(slow, "rwxr-xr-x")
    CONFIG.set { curl_path = slow, request_timeout = 500, debug = 3 }
    request_buf({ "GET http://localhost:3001/slow" }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.equal(124, last_response().code)
    assert.is_truthy(last_response().errors:find("Request timed out (500 ms)", 1, true))
    assert.is_truthy(table.concat(output.log, "\n"):find("Request timed out (500 ms)", 1, true))
  end)

  -- @scenario specs/behaviours/script-run.feature: A failed request logs its URL, its line and the curl error text
  -- @scenario specs/behaviours/proto-request-run.feature: A failed request logs its URL and the line where it starts
  it("a failed request logs its URL, its line and the curl error text", function()
    -- a real process stands in for curl: it reports that nothing listens on the port and exits with status 7
    local failing = dir .. "/failing-curl"
    write_lines(failing, {
      "#!/bin/sh",
      "echo '* Trying 127.0.0.1:9...' >&2",
      "echo '* Failed to connect to 127.0.0.1 port 9' >&2",
      "echo 'curl: (7) Failed to connect to 127.0.0.1 port 9: Connection refused' >&2",
      "exit 7",
    })
    vim.fn.setfperm(failing, "rwxr-xr-x")
    CONFIG.set { curl_path = failing, debug = 3 }
    request_buf({ "GET http://127.0.0.1:9/" }, dir .. "/api/test.http")

    run_and_wait(0)
    vim.wait(5000, function()
      return #DB.global_data.responses >= 1
    end, 10)

    local printed = table.concat(output.log, "\n")
    -- the notice names the line where the request starts, which is line 1 of this buffer (PROTO-16)
    assert.is_truthy(printed:find("Errors in request http://127.0.0.1:9/ at line: 1", 1, true))
    assert.is_truthy(printed:find("curl: (7) Failed to connect to 127.0.0.1 port 9", 1, true))
  end)

  -- @scenario specs/behaviours/script-run.feature: A body over ui.max_response_size shows a size notice and the path to the full body
  -- @scenario specs/behaviours/proto-request-run.feature: A response body over the size limit shows a notice and the file path
  it("a body over ui.max_response_size shows a size notice and the path to the full body", function()
    CONFIG.set { ui = { max_response_size = 1024 } }
    curl.stub { ["*"] = { body = string.rep("x", 5 * 1024) } }
    request_buf({ "GET http://localhost:3001/large" }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.equal("The size of response is > 1Kb.\nPath to response: " .. GLOBALS.BODY_FILE, last_response().body)
  end)

  -- @scenario specs/behaviours/script-run.feature: An empty body shows No response body and points to the Verbose output
  it("an empty body shows No response body and points to the Verbose output", function()
    curl.stub { ["*"] = { body = "", stats = '{"response_code": 204}' } }
    request_buf({ "GET http://localhost:3001/empty" }, dir .. "/api/test.http")

    run_and_wait(1)

    local ui_buf = vim.fn.bufnr(GLOBALS.UI_ID)
    local shown = h.get_buf_lines(ui_buf):to_string()
    assert.is_truthy(shown:find("No response body", 1, true))
    assert.is_truthy(shown:find("Verbose output", 1, true))
  end)
end)
