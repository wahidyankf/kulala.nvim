-- Unit binding for editor-run-requests.feature.
-- Behaviour unit specs. Hermetic: every boundary is a double for one test (see tests/unit/README.md).
local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Keymaps = require("kulala.config.keymaps")
local Kulala = require("kulala")
local UI = require("kulala.ui")

-- The doubles of the current test. after_each puts each back, in reverse order.
local reverts = {}
local curl_system -- the curl double that doubles.lua installs; it answers each curl command that is not held
local held -- curl jobs that never exit, so their run stays in progress
local hold_from -- the number of the curl command from which jobs are held (nil: none is held)
local ws -- the WebSocket connection that websocat opened in this test, or nil
local curl_count -- the curl commands started in this test
local killed -- the signals sent to held curl jobs

local function swap(owner, key, replacement)
  reverts[#reverts + 1] = stub(owner, key, replacement)
end

-- The websocat connection: it records what is written to it and what signal ends it.
local function new_connection()
  local conn = { writes = {}, pid = 1, closing = false }
  function conn.write(_, data)
    table.insert(conn.writes, data)
  end
  function conn.is_closing(self)
    return self.closing
  end
  function conn.kill(self, signal)
    self.killed = signal
    self.closing = true
  end
  return conn
end

-- Stands for vim.system: websocat opens a connection, and curl runs through the doubles unless it is held.
local function fake_system(cmd, opts, on_exit)
  if cmd[1] == "websocat" then
    ws = new_connection()
    return ws
  end

  curl_count = curl_count + 1
  if hold_from and curl_count >= hold_from then
    table.insert(D.sent, cmd) -- a held command is recorded here; the others are recorded by the curl double
    local job = { pid = 0 }
    function job.kill(_, signal)
      table.insert(killed, signal)
    end
    function job.is_closing()
      return false
    end
    table.insert(held, job)
    return job
  end

  return curl_system(cmd, opts, on_exit)
end

-- Opens a scratch buffer that holds the document. Its name ends in .http, so the whole buffer is the document.
local function open_document(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. ".http")
  vim.api.nvim_set_current_buf(buf)
  DB.set_current_buffer(buf)
  return buf
end

local function text_of(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

-- The text of the result window, or "" when it is not open.
local function result_text()
  local buf = UI.get_kulala_buffer()
  return buf and text_of(buf) or ""
end

-- The text of the progress footer, or "" when it is not shown.
local function footer_text()
  local buf = vim.fn.bufnr("kulala://requests_progress")
  return buf > 0 and text_of(buf) or ""
end

local function wait_for(predicate)
  return vim.wait(3000, predicate, 5)
end

local function contains(text, part)
  return text:find(part, 1, true) ~= nil
end

local function message_shown(text)
  return vim.iter(D.messages):any(function(m)
    return m == text
  end)
end

-- The callback of the normal-mode key lhs in the result window, as a key press runs it.
local function key_callback(buf, lhs)
  local map = vim.iter(vim.api.nvim_buf_get_keymap(buf, "n")):find(function(m)
    return m.lhs:lower() == lhs:lower()
  end)
  assert.is_not_nil(map, "no normal-mode map " .. lhs .. " in the result window")
  return map.callback
end

-- The callback of a key binding of the request buffer, found by the name the keymap table gives it.
local function binding(name)
  return Keymaps.default_global_keymaps[name]
end

local function sent_urls()
  return vim.tbl_map(D.url_of, D.sent)
end

describe("editor run requests", function()
  before_each(function()
    D.install()
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
    DB.global_data.responses = {}
    DB.global_data.previous_response_pos = 0
    ws, held, hold_from, killed, curl_count = nil, {}, nil, {}, 0

    curl_system = vim.system
    swap(vim, "system", fake_system)
    stub(vim.fn, "strftime", function()
      return "2023-11-14 22:13:20"
    end)
    -- A failure reported by the plugin would open a bug report; the double records it instead.
    swap(require("kulala.logger.bug_report"), "generate_bug_report", function(message)
      table.insert(D.messages, "bug report: " .. tostring(message))
    end)
  end)

  after_each(function()
    for i = #reverts, 1, -1 do
      reverts[i]:revert()
    end
    reverts = {}
    CMD.queue:reset()
    UI.close_kulala_buffer()
    DB.global_data.responses = {}
    DB.global_data.previous_response_pos = 0
    D.reset()
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Result window opens by itself after a request run
  it("opens the result window after the request runs, with no key press", function()
    open_document { "GET https://local.test/hello" }

    Kulala.run()

    assert.is_true(wait_for(function()
      return UI.get_kulala_window() ~= nil
    end))
    assert.are.equal(UI.get_kulala_buffer(), vim.api.nvim_win_get_buf(UI.get_kulala_window()))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Running the request under the cursor shows its response
  it("shows status 200 and the body hello for the request under the cursor", function()
    D.replies["https://local.test/hello"] = { headers = "HTTP/1.1 200 OK\n", body = "hello" }
    open_document { "GET https://local.test/hello" }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    Kulala.run()

    assert.is_true(wait_for(function()
      return contains(result_text(), "hello")
    end))
    assert.is_true(contains(result_text(), "Status: 200"))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Running all requests in the buffer shows the response of the last one
  it("shows the response of the third request after all requests run", function()
    D.replies["https://local.test/first"] = { body = "one" }
    D.replies["https://local.test/second"] = { body = "two" }
    D.replies["https://local.test/third"] = { body = "three" }
    open_document {
      "# @name first",
      "GET https://local.test/first",
      "",
      "###",
      "# @name second",
      "GET https://local.test/second",
      "",
      "###",
      "# @name third",
      "GET https://local.test/third",
    }

    Kulala.run_all()

    assert.is_true(wait_for(function()
      return contains(result_text(), "three")
    end))
    assert.is_false(contains(result_text(), "one"))
    assert.is_true(contains(result_text(), "Request: 3/3"))
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Running a visual selection sends each request inside it
  it("sends GET /first and GET /second from the selection and not GET /third", function()
    open_document {
      "GET https://local.test/first",
      "###",
      "GET https://local.test/second",
      "###",
      "GET https://local.test/third",
    }
    -- The selection runs from line 1 to line 3, in linewise visual mode.
    swap(vim.api, "nvim_get_mode", function()
      return { mode = "V", blocking = false }
    end)
    swap(vim.fn, "getpos", function(mark)
      if mark == "." then return { 0, 3, 1, 0 } end
      return { 0, 1, 1, 0 }
    end)

    Kulala.run()

    assert.is_true(wait_for(function()
      return CMD.queue.total == 2 and CMD.queue.done == 2
    end))
    assert.are.same({ "https://local.test/first", "https://local.test/second" }, sent_urls())
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Replay sends the last request again or warns when there is none
  it("sends the last request a second time when a request has run", function()
    open_document { "GET https://local.test/first" }
    Kulala.run()
    assert.is_true(wait_for(function()
      return #DB.global_data.responses == 1
    end))

    Kulala.replay()

    assert.is_true(wait_for(function()
      return #D.sent == 2
    end))
    assert.are.same({ "https://local.test/first", "https://local.test/first" }, sent_urls())
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Replay sends the last request again or warns when there is none
  it("warns No request to replay and sends nothing when no request has run", function()
    Kulala.replay()

    assert.is_true(message_shown("No request to replay"))
    assert.are.same({}, D.sent)
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Send keys on a request line send that request
  it("sends GET /ping when s is pressed on the request line", function()
    open_document { "GET https://local.test/ping" }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local map = binding("Send request")
    assert.are.equal("s", map[1])

    map[2]()

    assert.is_true(wait_for(function()
      return #D.sent == 1
    end))
    assert.are.same({ "https://local.test/ping" }, sent_urls())
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Send keys on a request line send that request
  it("sends GET /ping when Enter is pressed on the request line", function()
    open_document { "GET https://local.test/ping" }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local map = binding("Send request <cr>")
    assert.are.equal("<CR>", map[1])

    map[2]()

    assert.is_true(wait_for(function()
      return #D.sent == 1
    end))
    assert.are.same({ "https://local.test/ping" }, sent_urls())
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Shift-Enter sends a message over an open WebSocket
  it("sends the message line over the open WebSocket connection", function()
    open_document { "WS wss://local.test/socket" }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    Kulala.run()
    assert.is_true(wait_for(function()
      return ws ~= nil and UI.get_kulala_window() ~= nil
    end))
    assert.is_true(contains(result_text(), "Connected... Waiting for data."))

    local ui_buf = UI.get_kulala_buffer()
    vim.api.nvim_buf_set_lines(ui_buf, -1, -1, false, { '{"name":"world"}' })
    vim.api.nvim_set_current_win(UI.get_kulala_window())
    vim.api.nvim_win_set_cursor(0, { vim.api.nvim_buf_line_count(ui_buf), 0 })

    key_callback(ui_buf, "<S-CR>")()

    assert.are.same({ '{"name":"world"}\n' }, ws.writes)
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Ctrl-c in the result window stops running work or closes a WebSocket
  it("cancels the running request when Ctrl-c is pressed in the result window", function()
    hold_from = 2
    open_document { "GET https://local.test/first", "###", "GET https://local.test/second" }
    Kulala.run_all()
    assert.is_true(wait_for(function()
      return #DB.global_data.responses == 1 and #held == 1
    end))

    key_callback(UI.get_kulala_buffer(), "<C-c>")()

    assert.are.same({ 15 }, killed) -- the running request's process receives SIGTERM
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Ctrl-c in the result window stops running work or closes a WebSocket
  it("closes the WebSocket connection when Ctrl-c is pressed in the result window", function()
    open_document { "WS wss://local.test/socket" }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    Kulala.run()
    assert.is_true(wait_for(function()
      return ws ~= nil and UI.get_kulala_window() ~= nil
    end))

    key_callback(UI.get_kulala_buffer(), "<C-c>")()

    assert.are.equal(15, ws.killed)
    assert.is_falsy(require("kulala.cmd.websocket").is_active())
  end)

  -- @scenario specs/behaviours/editor-run-requests.feature: Footer counts finished requests while a run is in progress
  it("shows Running.. 1/3 with the Ctrl-c hint when one of three requests has finished", function()
    hold_from = 2
    open_document {
      "GET https://local.test/first",
      "###",
      "GET https://local.test/second",
      "###",
      "GET https://local.test/third",
    }

    Kulala.run_all()

    assert.is_true(wait_for(function()
      return contains(footer_text(), "Running.. 1/3")
    end))
    assert.is_true(contains(footer_text(), "press <C-c> to cancel"))
  end)
end)
