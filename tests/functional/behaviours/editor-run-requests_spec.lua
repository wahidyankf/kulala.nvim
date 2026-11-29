---@diagnostic disable: undefined-field, redefined-local
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local kulala = require("kulala")

local h = require("test_helper")

-- Real buffers, real windows and real key presses. The curl command and the WebSocket process are the stubbed ones.

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

local function text_of(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

-- The text of the result window, or "" when it is not open.
local function result_text()
  local buf = h.get_kulala_buf()
  return buf > 0 and text_of(buf) or ""
end

-- The text of the progress footer, or "" when it is not shown.
local function footer_text()
  local buf = vim.fn.bufnr("kulala://requests_progress")
  return buf > 0 and text_of(buf) or ""
end

-- Presses keys in the current window, through the mappings the editor has.
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

describe("editor run requests, integration", function()
  local curl, system, output, dir, saved_options, calls, hold_from, reverts

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub { ["*"] = { stats = '{"response_code": 200}' } }
    calls, hold_from, reverts = 0, nil, {}
    -- From the hold_from-th curl command on, the command never exits, so its run stays in progress.
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        calls = calls + 1
        sys.async = hold_from ~= nil and calls >= hold_from
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    -- The keymap names use the keys s and e. The default prefix <leader>R is cleared, so the keys are pressed as written.
    CONFIG.setup {
      default_view = "body",
      display_mode = "split",
      debug = true,
      global_keymaps = true,
      global_keymaps_prefix = "",
    }
    DB.global_data.responses = {}
    DB.global_data.replay = nil
    dir = vim.fn.tempname() .. "-editor-run"
  end)

  after_each(function()
    for i = #reverts, 1, -1 do
      reverts[i]:revert()
    end
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.fn.delete(dir, "rf")
  end)

  -- Writes the document to a real file and opens it in a buffer that has that path.
  local function request_buf(lines, path)
    write_lines(path, lines)
    h.create_buf(lines, path)
  end

  local function run_and_wait(n)
    kulala.run()
    system:wait(3000, function()
      return curl.requests_no >= n
    end)
  end

  -- @scenario specs/behaviours/editor-run-requests.feature: Result window opens by itself after a request run
  it("opens the result window by itself after the request runs", function()
    request_buf({ "GET http://localhost:3001/hello" }, dir .. "/api/test.http")

    kulala.run()
    system:wait(3000, function()
      return h.get_kulala_win() > 0
    end)

    assert.is_true(h.get_kulala_win() > 0)
    assert.equal(h.get_kulala_buf(), vim.api.nvim_win_get_buf(h.get_kulala_win()))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Running the request under the cursor shows its response
  it("shows status 200 and the body hello for the request under the cursor", function()
    curl.stub { ["http://localhost:3001/hello"] = { body = "hello", headers = "HTTP/1.1 200 OK\n\n" } }
    request_buf({ "GET http://localhost:3001/hello" }, dir .. "/api/test.http")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    run_and_wait(1)
    system:wait(3000, function()
      return result_text():find("hello", 1, true) ~= nil
    end)

    assert.is_truthy(result_text():find("Status: 200", 1, true))
    assert.is_truthy(result_text():find("hello", 1, true))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Running all requests in the buffer shows the response of the last one
  it("shows the response of the third request after all requests run", function()
    curl.stub {
      ["http://localhost:3001/first"] = { body = "one" },
      ["http://localhost:3001/second"] = { body = "two" },
      ["http://localhost:3001/third"] = { body = "three" },
    }
    request_buf({
      "# @name first",
      "GET http://localhost:3001/first",
      "",
      "###",
      "# @name second",
      "GET http://localhost:3001/second",
      "",
      "###",
      "# @name third",
      "GET http://localhost:3001/third",
    }, dir .. "/api/test.http")

    kulala.run_all()
    system:wait(3000, function()
      return result_text():find("three", 1, true) ~= nil
    end)

    assert.is_truthy(result_text():find("three", 1, true))
    assert.is_nil(result_text():find("one", 1, true))
    assert.is_truthy(result_text():find("Request: 3/3", 1, true))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Running a visual selection sends each request inside it
  it("sends GET /first and GET /second from a visual selection and not GET /third", function()
    request_buf({
      "GET http://localhost:3001/first",
      "###",
      "GET http://localhost:3001/second",
      "###",
      "GET http://localhost:3001/third",
    }, dir .. "/api/test.http")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    press("V2j")
    assert.equal("V", vim.api.nvim_get_mode().mode)

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no >= 2
    end)

    assert.are.same({ "http://localhost:3001/first", "http://localhost:3001/second" }, curl.requests)
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Replay sends the last request again or warns when there is none
  it("sends GET /first a second time when a request has run before", function()
    request_buf({ "GET http://localhost:3001/first" }, dir .. "/api/test.http")
    run_and_wait(1)

    kulala.replay()
    system:wait(3000, function()
      return curl.requests_no >= 2
    end)

    assert.are.same({ "http://localhost:3001/first", "http://localhost:3001/first" }, curl.requests)
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Replay sends the last request again or warns when there is none
  it("warns No request to replay and sends nothing when no request has run", function()
    kulala.replay()

    assert.is_truthy(table.concat(output.log, "\n"):find("No request to replay", 1, true))
    assert.equal(0, curl.requests_no)
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Send keys on a request line send that request
  it("sends GET /ping when s is pressed on the request line", function()
    request_buf({ "GET http://localhost:3001/ping" }, dir .. "/api/test.http")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    press("s")
    system:wait(3000, function()
      return curl.requests_no >= 1
    end)

    assert.are.same({ "http://localhost:3001/ping" }, curl.requests)
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Send keys on a request line send that request
  it("sends GET /ping when Enter is pressed on the request line", function()
    request_buf({ "GET http://localhost:3001/ping" }, dir .. "/api/test.http")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    press("<CR>")
    system:wait(3000, function()
      return curl.requests_no >= 1
    end)

    assert.are.same({ "http://localhost:3001/ping" }, curl.requests)
  end)

  -- The WebSocket process: it records each line written to it and each signal that ends it.
  local function stub_websocket()
    table.insert(
      reverts,
      stub(vim.fn, "executable", function()
        return 1
      end)
    )
    system.reset()
    system = h.System.stub({ "websocat" }, {
      on_call = function(sys)
        sys.async = true
      end,
      write = function(_, data)
        system.add_log { "write", data }
      end,
      kill = function(_, signal)
        system.add_log { "kill", signal }
      end,
    })
  end

  local function wait_for_log(entry)
    system:wait(3000, function()
      return vim.iter(system.log):any(function(e)
        return vim.deep_equal(e, entry)
      end)
    end)
  end

  -- @scenario specs/behaviours/editor-run-requests.feature: Shift-Enter sends a message over an open WebSocket
  it("sends the message line over the open WebSocket connection on Shift-Enter", function()
    stub_websocket()
    request_buf({ "WS wss://local.test/socket" }, dir .. "/api/test.http")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    kulala.run()
    system:wait(3000, function()
      return h.get_kulala_win() > 0 and result_text():find("Connected", 1, true) ~= nil
    end)

    local ui_buf = h.get_kulala_buf()
    vim.api.nvim_buf_set_lines(ui_buf, -1, -1, false, { '{"name":"world"}' })
    vim.api.nvim_set_current_win(h.get_kulala_win())
    vim.api.nvim_win_set_cursor(0, { vim.api.nvim_buf_line_count(ui_buf), 0 })

    press("<S-CR>")

    wait_for_log { "write", '{"name":"world"}\n' }
    assert.is_truthy(vim.iter(system.log):any(function(e)
      return vim.deep_equal(e, { "write", '{"name":"world"}\n' })
    end))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Ctrl-c in the result window stops running work or closes a WebSocket
  it("closes the WebSocket connection on Ctrl-c in the result window", function()
    stub_websocket()
    request_buf({ "WS wss://local.test/socket" }, dir .. "/api/test.http")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    kulala.run()
    system:wait(3000, function()
      return h.get_kulala_win() > 0
    end)

    vim.api.nvim_set_current_win(h.get_kulala_win())
    press("<C-c>")

    wait_for_log { "kill", 15 }
    assert.is_truthy(vim.iter(system.log):any(function(e)
      return vim.deep_equal(e, { "kill", 15 })
    end))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Ctrl-c in the result window stops running work or closes a WebSocket
  it("cancels the running request on Ctrl-c in the result window", function()
    hold_from = 2
    request_buf({
      "GET http://localhost:3001/first",
      "###",
      "GET http://localhost:3001/second",
    }, dir .. "/api/test.http")
    kulala.run_all()
    system:wait(3000, function()
      return #DB.global_data.responses == 1 and curl.requests_no >= 2
    end)

    vim.api.nvim_set_current_win(h.get_kulala_win())
    press("<C-c>")
    wait_for_log { "kill", 15 }
    -- The held command now finishes with success; a cancelled request stores no response.
    system.args.on_exit { code = 0, signal = 0, stdout = '{"response_code": 200}', stderr = "" }
    vim.wait(300)

    assert.equal(1, #DB.global_data.responses)
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Footer counts finished requests while a run is in progress
  it("shows Running.. 1/3 with the Ctrl-c hint when one of three requests has finished", function()
    hold_from = 2
    request_buf({
      "GET http://localhost:3001/first",
      "###",
      "GET http://localhost:3001/second",
      "###",
      "GET http://localhost:3001/third",
    }, dir .. "/api/test.http")

    kulala.run_all()
    system:wait(3000, function()
      return footer_text():find("Running.. 1/3", 1, true) ~= nil
    end)

    assert.is_truthy(footer_text():find("Running.. 1/3", 1, true))
    assert.is_truthy(footer_text():find("press <C-c> to cancel", 1, true))
  end)
end)
