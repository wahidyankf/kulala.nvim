-- Unit binding for proto-request-run.feature.
-- Hermetic: a document runs through the real command queue and the result window. curl is the doubles' curl, so no
-- process starts and no server answers. The reply of each test is set on the doubles; a stderr trace or a chunked
-- stream is sent by a local double around the doubles' curl.
local CONFIG = require("kulala.config")
local Cmd = require("kulala.cmd")
local DB = require("kulala.db")
local Kulala = require("kulala")
local UI = require("kulala.ui")

local D = require("unit.behaviours.doubles")
local Waits = require("unit.waits")

local snapshot

local function flag_value(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function result_text()
  local buf = UI.get_kulala_buffer()
  return buf and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") or ""
end

-- True once the result window holds the text: the user sees it.
local function shows(text)
  return vim.wait(3000, function()
    return result_text():find(text, 1, true) ~= nil
  end, 5)
end

local function logged(text)
  ---@param message string
  return vim.iter(D.messages):any(function(message)
    return message:find(text, 1, true) ~= nil
  end)
end

local function sent_urls()
  return vim.iter(D.sent):map(D.url_of):totable()
end

-- Lets the queued run finish its scheduled steps: the callbacks queued before this call all run first.
local function settle()
  Waits.drain()
end

-- Puts the document in a scratch buffer, with the cursor on line `line`, and returns the buffer.
local function load_doc(lines, line)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. ".http")
  vim.api.nvim_set_current_buf(buf)
  DB.set_current_buffer(buf)
  vim.api.nvim_win_set_cursor(0, { line or 1, 0 })
  return buf
end

-- Runs the request under the cursor, as the user does from the buffer.
local function run_at(lines, line)
  load_doc(lines, line)
  Kulala.run()
end

-- Runs every request in the buffer, as the user does with the run-all key.
local function run_all(lines)
  load_doc(lines, 1)
  Kulala.run_all()
end

local function wait_responses(n)
  return vim.wait(3000, function()
    return #DB.global_data.responses >= n
  end, 5)
end

local function last_response()
  return DB.global_data.responses[#DB.global_data.responses]
end

-- Gives every curl run of the test the stderr text that curl -v writes, before the doubles finish the run.
local function trace_on_stderr(trace)
  local curl = vim.system
  stub(vim, "system", function(cmd, opts, on_exit)
    if opts and opts.stderr then opts.stderr(nil, trace) end
    return curl(cmd, opts, on_exit)
  end)
end

describe("Running a request and reading its result (unit)", function()
  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    DB.global_data.responses = {}
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
  end)

  after_each(function()
    settle()
    pcall(Kulala.close)
    Cmd.queue:reset()
    snapshot:revert()
    D.reset()
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: Verbose output shows the curl trace and the payload that was sent
  it("shows the curl -v trace and a Payload section that holds the sent body", function()
    CONFIG.get().default_view = "verbose"
    trace_on_stderr("> POST /items HTTP/1.1\n> Host: api.example.com\n< HTTP/1.1 200 OK\n")
    D.replies["*"] = { body = '{"ok": true}' }

    run_at({ "POST https://api.example.com/items", "Content-Type: application/json", "", '{"name": "world"}' }, 1)

    assert.is_true(shows("> POST /items HTTP/1.1"))
    assert.is_true(shows("> Payload:"))
    assert.is_true(shows('{"name": "world"}'))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A request that times out shows the timeout in milliseconds
  it("shows Request timed out with the configured request_timeout in milliseconds", function()
    CONFIG.get().default_view = "verbose"
    CONFIG.get().request_timeout = 1000
    D.replies["*"] = { code = 124 }

    run_at({ "GET https://api.example.com/silent" }, 1)

    assert.is_true(shows("Request timed out (1000 ms)"))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A failed request logs its URL and the line where it starts
  it("logs the URL and the line where the failed request starts", function()
    local lines = {}
    for i = 1, 11 do
      lines[i] = ""
    end
    lines[12] = "GET https://localhost:9/fail"
    trace_on_stderr("curl: (7) Failed to connect to localhost port 9\n")
    D.replies["*"] = { code = 7 }

    run_at(lines, 12)

    -- The number is the line where the request starts (12), not the icon line that the parser sets one past it.
    assert.is_true(vim.wait(3000, function()
      return logged("Errors in request https://localhost:9/fail at line: 12")
    end, 5))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A successful GET writes no error log
  it("a successful GET logs no Errors in request message", function()
    -- the verbose trace ends at a request-header line with no line end, as a trace cut short would
    trace_on_stderr("> GET /ok HTTP/1.1\n> Host: api.example.com")
    D.replies["*"] = { body = '{"ok": true}' }

    run_at({ "GET https://api.example.com/ok" }, 1)

    assert.is_true(wait_responses(1))
    settle()
    assert.is_true(last_response().status)
    assert.is_false(logged("Errors in request"))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: halt_on_error decides whether the requests after a failure still run
  it("with halt_on_error true the second request is not sent after the first fails", function()
    CONFIG.get().halt_on_error = true
    D.replies["https://api.example.com/fail"] = { code = 7 }
    D.replies["https://api.example.com/next"] = { body = "second-body" }

    run_all { "GET https://api.example.com/fail", "###", "GET https://api.example.com/next" }
    vim.wait(3000, function()
      return #D.sent >= 1
    end, 5)
    settle()

    assert.same({ "https://api.example.com/fail" }, sent_urls())
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: halt_on_error decides whether the requests after a failure still run
  it("with halt_on_error false the second request is sent and its response is shown", function()
    CONFIG.get().halt_on_error = false
    D.replies["https://api.example.com/fail"] = { code = 7 }
    D.replies["https://api.example.com/next"] = { body = "second-body" }

    run_all { "GET https://api.example.com/fail", "###", "GET https://api.example.com/next" }

    assert.is_true(shows("second-body"))
    assert.same({ "https://api.example.com/fail", "https://api.example.com/next" }, sent_urls())
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A status of 400 or higher marks the response as failed
  it("a status of 399 marks the response as successful", function()
    D.replies["*"] = { stats = '{ "response_code": 399 }' }

    run_at({ "GET https://api.example.com/status" }, 1)

    assert.is_true(wait_responses(1))
    assert.is_true(last_response().status)
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A status of 400 or higher marks the response as failed
  it("a status of 400 marks the response as failed", function()
    D.replies["*"] = { stats = '{ "response_code": 400 }' }

    run_at({ "GET https://api.example.com/status" }, 1)

    assert.is_true(wait_responses(1))
    assert.is_false(last_response().status)
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A response body over the size limit shows a notice and the file path
  it("shows a notice that the body is too large, with the path of the file that holds it", function()
    CONFIG.get().ui.max_response_size = 1024
    D.replies["*"] = { body = string.rep("x", 5 * 1024) }

    run_at({ "GET https://api.example.com/large" }, 1)
    assert.is_true(vim.wait(3000, function()
      return #D.sent >= 1
    end, 5))

    local body_path = flag_value(D.sent[1], "-o")
    assert.is_true(shows("The size of response is > 1Kb."))
    assert.is_true(shows("Path to response: " .. body_path))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: An empty response body shows a hint to check the verbose output
  it("shows the No response body hint when the server answers with an empty body", function()
    D.replies["*"] = { body = "", stats = '{ "response_code": 204 }' }

    run_at({ "GET https://api.example.com/empty" }, 1)

    assert.is_true(shows("No response body (check Verbose output)"))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: Chunked response lines appear in the buffer as they arrive
  it("shows the first chunk in the buffer before the last chunk has arrived", function()
    local first, middle, last = "first chunk\n", "middle chunk\n", "last chunk\n"
    local body_path, finish
    stub(vim, "system", function(cmd, opts, on_exit)
      body_path = flag_value(cmd, "-o")
      D.files[body_path] = first
      opts.stderr(nil, "* Connected to api.example.com port 443\n")
      finish = function()
        D.files[body_path] = first .. middle .. last
        on_exit { code = 0, stdout = '{ "response_code": 200 }', stderr = "", signal = 0 }
      end
      return {}
    end)

    run_at({ "# @accept chunked", "GET https://api.example.com/stream" }, 2)

    assert.is_true(shows("first chunk"))
    assert.is_nil(result_text():find(last, 1, true))
    finish()
    assert.is_true(shows("last chunk"))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A before_request script that returns false stops the request from being sent
  it("sends nothing and shows no response when before_request returns false", function()
    CONFIG.get().before_request = function()
      return false
    end

    run_at({ "GET https://api.example.com/blocked" }, 1)
    settle()

    assert.same({}, D.sent)
    assert.same({}, DB.global_data.responses)
    assert.is_nil(result_text():find("No response body", 1, true))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A request that cannot be parsed logs a warning
  it("logs a warning that the request at the line could not be parsed, and sends nothing", function()
    run_at({ "GET" }, 1)
    settle()

    assert.is_true(logged("Request at line: 1 could not be parsed"))
    assert.same({}, D.sent)
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: Running on a line that holds no request logs an error
  it("logs No request found at current line and sends nothing", function()
    run_at({ "GET https://api.example.com/first", "", "###", "", "# a note, not a request" }, 5)
    settle()

    assert.is_true(logged("No request found at current line"))
    assert.same({}, D.sent)
  end)
end)
