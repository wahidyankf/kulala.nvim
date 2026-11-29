-- Integration binding for proto-request-run.feature: real request files and buffers, the real command queue and result
-- window, and curl replaced by the stub that writes its reply files. Where a scenario needs a stream, or a process that
-- does not end on its own, a real shell script stands in for curl.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local kulala = require("kulala")

local h = require("test_helper")

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

local function settle()
  vim.wait(300, function()
    return false
  end, 5)
end

describe("running a request and reading its result, integration", function()
  local curl, system, output, dir, saved_options, sent, snapshot

  -- The request file must exist on disk, or the plugin takes the working directory as the request folder.
  local function request_buf(lines)
    write_lines(dir .. "/api/test.http", lines)
    return h.create_buf(lines, dir .. "/api/test.http")
  end

  local function run_and_wait(n)
    DB.set_current_buffer()
    kulala.run()
    vim.wait(5000, function()
      return #DB.global_data.responses >= n and curl.requests_no >= n
    end, 10)
  end

  -- The text the result window shows now.
  local function ui_text()
    local ui_buf = vim.fn.bufnr(GLOBALS.UI_ID)
    return ui_buf > 0 and h.get_buf_lines(ui_buf):to_string() or ""
  end

  -- True when the messages printed so far, or the output log, hold the text.
  local function logged(text)
    local printed = vim.api.nvim_exec2("messages", { output = true }).output .. table.concat(output.log, "\n")
    return printed:find(text, 1, true) ~= nil
  end

  before_each(function()
    snapshot = assert:snapshot()
    DB.current_request = nil
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    sent = {}
    system = h.System.stub({ "curl" }, {
      on_call = function(job)
        table.insert(sent, job.args.cmd)
        curl.request(job)
      end,
    })
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
    DB.global_data.responses = {}
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. "/api", "p")
    vim.cmd("messages clear")
  end)

  after_each(function()
    -- releases a streaming script that is still waiting for its last chunk
    if dir then vim.fn.writefile({ "" }, dir .. "/chunks-released") end
    settle()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    snapshot:revert()
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: Verbose output shows the curl trace and the payload that was sent
  it("shows the curl -v trace and a Payload section that holds the sent body", function()
    CONFIG.set { default_view = "verbose" }
    curl.stub { ["*"] = { body = "{}", errors = "> POST /items HTTP/1.1\n> Host: localhost\n< HTTP/1.1 200 OK\n" } }
    request_buf { "POST http://localhost:3001/items", "Content-Type: application/json", "", '{"name": "world"}' }

    run_and_wait(1)

    assert.is_true(vim.tbl_contains(sent[1], "-v"))
    local shown = ui_text()
    assert.is_truthy(shown:find("> POST /items HTTP/1.1", 1, true))
    assert.is_truthy(shown:find("> Payload:", 1, true))
    assert.is_truthy(shown:find('{"name": "world"}', 1, true))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A successful GET writes no error log
  it("a successful GET writes no Errors in request message", function()
    -- the verbose trace ends at a request-header line with no line end, as a trace cut short would
    curl.stub {
      ["*"] = { body = "{}", stats = '{"response_code": 200}', errors = "> GET /ok HTTP/1.1\n> Host: localhost" },
    }
    request_buf { "GET http://localhost:3001/ok" }

    run_and_wait(1)
    settle()

    assert.is_true(DB.global_data.responses[1].status)
    assert.is_false(logged("Errors in request"))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: halt_on_error decides whether the requests after a failure still run
  it("with halt_on_error true the second request is not sent after the first fails", function()
    CONFIG.set { halt_on_error = true }
    curl.stub { ["http://localhost:3001/one"] = { stats = '{"response_code": 500}' } }
    request_buf { "GET http://localhost:3001/one", "###", "GET http://localhost:3001/two" }

    DB.set_current_buffer()
    kulala.run_all()
    vim.wait(5000, function()
      return curl.requests_no >= 1
    end, 10)
    settle()

    assert.equal(1, curl.requests_no)
    assert.is_false(vim.tbl_contains(curl.requests, "http://localhost:3001/two"))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: halt_on_error decides whether the requests after a failure still run
  it("with halt_on_error false the second request is sent and its response is shown", function()
    CONFIG.set { halt_on_error = false }
    curl.stub {
      ["http://localhost:3001/one"] = { stats = '{"response_code": 500}' },
      ["http://localhost:3001/two"] = { stats = '{"response_code": 200}', body = '{"second": true}' },
    }
    request_buf { "GET http://localhost:3001/one", "###", "GET http://localhost:3001/two" }

    DB.set_current_buffer()
    kulala.run_all()
    vim.wait(5000, function()
      return curl.requests_no >= 2 and ui_text():find('"second": true', 1, true) ~= nil
    end, 10)

    assert.equal(2, curl.requests_no)
    assert.equal("http://localhost:3001/two", curl.requests[2])
    assert.is_truthy(ui_text():find('"second": true', 1, true))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: An empty response body shows a hint to check the verbose output
  it("an empty body shows the hint No response body (check Verbose output)", function()
    curl.stub { ["*"] = { body = "", stats = '{"response_code": 204}' } }
    request_buf { "GET http://localhost:3001/empty" }

    run_and_wait(1)

    assert.is_truthy(ui_text():find("No response body (check Verbose output)", 1, true))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: Chunked response lines appear in the buffer as they arrive
  it("chunked response lines appear in the buffer as they arrive", function()
    -- a real process writes the first chunk into the body file before it reports the connection, so the file exists
    -- when the stderr line arrives; then it waits until the test releases the rest
    local gate = dir .. "/chunks-released"
    local script = dir .. "/streaming-curl"
    write_lines(script, {
      "#!/bin/sh",
      'out=""',
      'prev=""',
      'for arg in "$@"; do',
      '  if [ "$prev" = "-o" ]; then out="$arg"; fi',
      '  prev="$arg"',
      "done",
      'printf \'{"part": "one"}\\n\' > "$out"',
      'echo "* Connected to localhost port 3001" >&2',
      'while [ ! -f "' .. gate .. '" ]; do sleep 0.05; done',
      'printf \'{"part": "one"}\\n{"part": "three"}\\n\' > "$out"',
      "printf '{\"response_code\": 200}'",
    })
    vim.fn.setfperm(script, "rwxr-xr-x")
    CONFIG.set { curl_path = script }
    request_buf { "# @accept chunked", "GET http://localhost:3001/stream" }

    DB.set_current_buffer()
    kulala.run()

    assert.is_true(vim.wait(5000, function()
      return ui_text():find('"part": "one"', 1, true) ~= nil
    end, 10))
    assert.is_nil(ui_text():find('"three"', 1, true))

    vim.fn.writefile({ "" }, gate)

    -- the last chunk reaches the body file once the server has sent it
    assert.is_true(vim.wait(5000, function()
      return table.concat(vim.fn.readfile(GLOBALS.BODY_FILE), "\n"):find('"three"', 1, true) ~= nil
    end, 10))
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A before_request script that returns false stops the request from being sent
  it("a before_request script that returns false stops the request from being sent", function()
    CONFIG.set {
      before_request = function()
        return false
      end,
    }
    request_buf { "GET http://localhost:3001/skipped" }

    DB.set_current_buffer()
    kulala.run()
    settle()

    assert.equal(0, curl.requests_no)
    assert.equal(0, #DB.global_data.responses)
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: A request that cannot be parsed logs a warning
  it("a request that cannot be parsed logs a warning", function()
    request_buf { "GET" }

    DB.set_current_buffer()
    kulala.run()

    assert.is_true(vim.wait(5000, function()
      return logged("could not be parsed")
    end, 10))
    assert.equal(0, curl.requests_no)
  end)

  -- @scenario specs/behaviours/proto-request-run.feature: Running on a line that holds no request logs an error
  it("running on a line that holds no request logs an error and sends nothing", function()
    local buf = request_buf { "GET http://localhost:3001/first", "", "###", "", "# a note, not a request" }
    vim.api.nvim_set_current_buf(buf)
    DB.set_current_buffer(buf)
    vim.api.nvim_win_set_cursor(0, { 5, 0 })

    kulala.run()

    assert.is_true(vim.wait(5000, function()
      return logged("No request found at current line")
    end, 10))
    settle()
    assert.equal(0, curl.requests_no)
  end)
end)
