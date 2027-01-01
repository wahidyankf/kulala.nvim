-- End-to-end examples for sending requests from an http buffer. Each test opens a real .http file in a real buffer,
-- runs the plugin's own command, and checks what the real curl sent to the loopback server and what the plugin shows.
local CMD = require("kulala.cmd")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local helper = require("e2e.helper")
local kulala = require("kulala")

local function sent(server)
  return vim.tbl_map(
    ---@param request kulala.test.ReceivedRequest
    function(request)
      return request.method .. " " .. request.target
    end,
    server.requests
  )
end

-- Waits until the server has received n requests, the plugin has stored n more responses and shown them.
local function wait_for_responses(server, before, n)
  helper.wait_for("the responses to be shown", function()
    return #server.requests >= n
      and #DB.global_data.responses >= before + n
      and CMD.queue.status ~= "running"
      and vim.fn.bufnr(GLOBALS.UI_ID) > 0
  end)
end

-- Sends a key in the current buffer as the user does, through the mappings.
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

describe("end-to-end: sending requests from an http buffer", function()
  local server, scratch

  before_each(function()
    -- The send keys are the global keymaps: "s" is mapped under the leader R prefix, and <CR> works in http buffers.
    helper.fresh_state { global_keymaps = true }
  end)

  after_each(function()
    -- Stopping the server first ends a request that never gets a reply, so the next test starts with an idle queue.
    if server then server.stop() end
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Result window opens by itself after a request run
  it("opens the result window by itself after a request run", function()
    server = helper.start_server { ["GET /hello"] = { status = 200, body = "hello" } }
    scratch = helper.open_http_file { "GET " .. server.url("/hello") }
    local before = #DB.global_data.responses

    kulala.run()
    wait_for_responses(server, before, 1)

    local ui = vim.fn.bufnr(GLOBALS.UI_ID)
    assert.is_true(ui > 0 and vim.fn.bufwinid(ui) ~= -1)
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Running the request under the cursor shows its response
  it("sends the request under the cursor and shows status 200 and the body hello", function()
    server = helper.start_server { ["GET /hello"] = { status = 200, body = "hello" } }
    scratch = helper.open_http_file { "GET " .. server.url("/hello") }
    local before = #DB.global_data.responses

    kulala.run()
    wait_for_responses(server, before, 1)

    assert.are.same({ "GET /hello" }, sent(server))
    assert.are.equal(200, DB.global_data.responses[#DB.global_data.responses].response_code)
    assert.is_not_nil(helper.result_text():find("hello", 1, true))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Running all requests in the buffer shows the response of the last one
  it("runs every request in the buffer and shows the response of the last one", function()
    server = helper.start_server {
      ["GET /first"] = { status = 200, body = "first-body" },
      ["GET /second"] = { status = 200, body = "second-body" },
      ["GET /third"] = { status = 200, body = "third-body" },
    }
    scratch = helper.open_http_file {
      "### first",
      "GET " .. server.url("/first"),
      "",
      "### second",
      "GET " .. server.url("/second"),
      "",
      "### third",
      "GET " .. server.url("/third"),
    }
    local before = #DB.global_data.responses

    kulala.run_all()
    wait_for_responses(server, before, 3)

    assert.are.same({ "GET /first", "GET /second", "GET /third" }, sent(server))
    assert.is_not_nil(helper.result_text():find("third-body", 1, true))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Running a visual selection sends each request inside it
  it("sends each request inside the visual selection and no other", function()
    server = helper.start_server {
      ["GET /first"] = { status = 200, body = "{}" },
      ["GET /second"] = { status = 200, body = "{}" },
      ["GET /third"] = { status = 200, body = "{}" },
    }
    scratch = helper.open_http_file {
      "### first",
      "GET " .. server.url("/first"),
      "",
      "### second",
      "GET " .. server.url("/second"),
      "",
      "### third",
      "GET " .. server.url("/third"),
    }
    local before = #DB.global_data.responses
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    press("V")
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    press("<CR>")
    wait_for_responses(server, before, 2)

    assert.are.same({ "GET /first", "GET /second" }, sent(server))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Replay sends the last request again or warns when there is none
  it("sends the last request a second time when the user replays", function()
    server = helper.start_server { ["GET /first"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file { "GET " .. server.url("/first") }
    local before = #DB.global_data.responses
    kulala.run()
    wait_for_responses(server, before, 1)

    local again = #DB.global_data.responses
    kulala.replay()
    wait_for_responses(server, again, 1)

    assert.are.same({ "GET /first", "GET /first" }, sent(server))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Replay sends the last request again or warns when there is none
  it("warns No request to replay and sends nothing when no request has run", function()
    server = helper.start_server { ["GET /first"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file { "GET " .. server.url("/first") }
    local notices = helper.record_log()
    DB.global_update().replay = nil -- no request has run in this Neovim session

    kulala.replay()

    assert.are.same({}, sent(server))
    ---@param notice kulala.test.Notice
    assert.is_truthy(vim.iter(notices):find(function(notice)
      return notice.message:find("No request to replay", 1, true)
    end))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Send keys on a request line send that request
  it("sends the request on the cursor line when the user presses s", function()
    server = helper.start_server { ["GET /ping"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file { "GET " .. server.url("/ping") }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local before = #DB.global_data.responses

    press((vim.g.mapleader or "\\") .. "Rs")
    wait_for_responses(server, before, 1)

    assert.are.same({ "GET /ping" }, sent(server))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Send keys on a request line send that request
  it("sends the request on the cursor line when the user presses Enter", function()
    server = helper.start_server { ["GET /ping"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file { "GET " .. server.url("/ping") }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local before = #DB.global_data.responses

    press("<CR>")
    wait_for_responses(server, before, 1)

    assert.are.same({ "GET /ping" }, sent(server))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Ctrl-c in the result window stops running work or closes a WebSocket
  it("cancels the running request when the user presses Ctrl-c in the result window", function()
    server = helper.start_server { ["GET /slow"] = { status = 200, hang = true } }
    scratch = helper.open_http_file { "GET " .. server.url("/slow") }
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for("the request to be sent", function()
      return #server.requests == 1
    end)

    kulala.open()
    vim.api.nvim_set_current_win(vim.fn.bufwinid(vim.fn.bufnr(GLOBALS.UI_ID)))
    press("<C-c>")
    helper.wait_for("the running request to be cancelled", function()
      return CMD.queue.status ~= "running"
    end)

    assert.are.same({ "GET /slow" }, sent(server))
    assert.are.equal(before, #DB.global_data.responses)
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Footer counts finished requests while a run is in progress
  it("counts the finished requests in the footer while a run is in progress", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "{}" },
      ["GET /two"] = { status = 200, hang = true },
      ["GET /three"] = { status = 200, body = "{}" },
    }
    scratch = helper.open_http_file {
      "### one",
      "GET " .. server.url("/one"),
      "",
      "### two",
      "GET " .. server.url("/two"),
      "",
      "### three",
      "GET " .. server.url("/three"),
    }
    kulala.run_all()

    helper.wait_for("the footer to read Running.. 1/3", function()
      local buf = vim.fn.bufnr("kulala://requests_progress")
      return buf > 0
        and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("Running.. 1/3", 1, true) ~= nil
    end)

    vim.api.nvim_set_current_win(vim.fn.bufwinid(vim.fn.bufnr(GLOBALS.UI_ID)))
    press("<C-c>")
    helper.wait_for("the run to be cancelled", function()
      return CMD.queue.status ~= "running"
    end)
  end)
end)
