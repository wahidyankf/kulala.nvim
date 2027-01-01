-- Unit binding for proto-websocket.feature (contract C13). A WS request runs through the real parser and command
-- queue. websocat is a double of vim.system: it records the command, what is written to the connection and the
-- signal that ends it, and the test calls its output and exit handlers. Every other command goes to the curl
-- double. The messages the user sees are read back from the response, and a key is pressed by calling the function
-- that its keymap runs. No process, file or network is touched.
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local UI = require("kulala.ui")
local WS = require("kulala.cmd.websocket")
-- Loaded before any test runs: the first load of the plugin modules reads their stdpath, which the hermetic helper refuses.
require("kulala")

local curl_system -- the curl double that D.install put in place
local connections -- every websocat connection that the test opened, in order

local function new_connection(cmd, opts, on_exit)
  local conn = { cmd = cmd, opts = opts, on_exit = on_exit, writes = {}, pid = 1, closing = false }
  function conn.write(self, data)
    table.insert(self.writes, data)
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

-- Stands for vim.system: websocat opens a connection, and every other command goes to the curl double.
local function fake_system(cmd, opts, on_exit)
  if cmd[1] ~= "websocat" then return curl_system(cmd, opts, on_exit) end
  local conn = new_connection(cmd, opts, on_exit)
  table.insert(connections, conn)
  return conn
end

-- The response of the last request that ran.
local function last_response()
  local responses = DB.global_data.responses
  return responses[#responses]
end

-- True when a line of the text is exactly the given line.
local function has_line(text, line)
  return vim.iter(vim.split(text, "\n", { plain = true })):any(function(l)
    return l == line
  end)
end

describe("WebSocket connections", function()
  local snapshot

  -- Puts the cursor on a line of a scratch buffer that becomes the current buffer, and returns the buffer.
  local function scratch_with(lines)
    local buf = vim.api.nvim_create_buf(false, true)
    D.bufs[#D.bufs + 1] = buf
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    return buf
  end

  -- The response position is state that D.reset does not clear: a stale 0 would hide every response.
  local function clear_position()
    DB.global_update().current_response_pos = nil
  end

  before_each(function()
    D.install()
    D.replies["*"] = { headers = "HTTP/1.1 200 OK\n\n", body = "", code = 0, stats = '{ "response_code": 200 }' }
    clear_position()
    curl_system = vim.system
    connections = {}
    snapshot = assert:snapshot()
    stub(vim, "system", fake_system)
  end)

  after_each(function()
    WS.close()
    snapshot:revert()
    clear_position()
    D.reset()
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A WS request opens a connection and sends its body first
  it("opens a websocat connection to the URL and writes the body as the first message", function()
    D.run { "WS wss://echo.example.com", "", '{"name": "world"}' }

    assert.are.equal(1, #connections)
    assert.are.same({ "websocat", "wss://echo.example.com" }, connections[1].cmd)
    assert.are.equal('{"name": "world"}\n', connections[1].writes[1])
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A received message is shown with an arrow prefix
  it("shows a received message as a line with the arrow prefix", function()
    D.run { "WS wss://echo.example.com" }

    connections[1].opts.stdout(nil, "hello\n")
    vim.wait(1000, function()
      return has_line(last_response().body, "=> hello")
    end, 5)

    assert.is_true(has_line(last_response().body, "=> hello"))
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: Enter or Shift-Enter sends the message in the buffer
  it("sends the message on the current line when Enter is pressed", function()
    D.run { "WS wss://echo.example.com" }
    scratch_with { "ping" }

    UI.keymap_enter()

    assert.are.same({ "ping\n" }, connections[1].writes)
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: Enter or Shift-Enter sends the message in the buffer
  it("sends the message in the visual selection when Shift-Enter is pressed", function()
    D.run { "WS wss://echo.example.com" }
    scratch_with { "ping" }
    -- the selection is one line, so the mode is visual line and the Esc that the code sends is a no-op here
    stub(vim.api, "nvim_get_mode", function()
      return { mode = "V", blocking = false }
    end)
    stub(vim.api, "nvim_input", function() end)

    require("kulala.cmd.websocket").send()

    assert.are.same({ "ping\n" }, connections[1].writes)
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: Ctrl-C closes the WebSocket connection
  it("closes the connection when Ctrl-C is pressed", function()
    D.run { "WS wss://echo.example.com" }

    UI.interrupt_requests()

    assert.are.equal(15, connections[1].killed)
    assert.is_falsy(WS.is_active())
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A closed connection shows Connection closed with code -1
  it("shows Connection closed and sets code -1 when the server closes the connection", function()
    D.run { "WS wss://echo.example.com" }

    connections[1].on_exit { code = 0 }
    vim.wait(1000, function()
      return last_response().code == -1
    end, 5)

    assert.are.equal(-1, last_response().code)
    assert.is_true(has_line(last_response().body, "Connection closed"))
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A new WS request closes the connection that is already open
  it("closes the open connection and opens a new one for the next WS request", function()
    D.run { "WS wss://echo.example.com" }
    D.run { "WS wss://echo.example.com/other" }

    assert.are.equal(2, #connections)
    assert.are.equal(15, connections[1].killed)
    assert.are.same({ "websocat", "wss://echo.example.com/other" }, connections[2].cmd)
    assert.is_false(connections[2].closing)
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: Sending a message with no open connection does nothing and shows nothing
  it("sends nothing and shows nothing when no connection is open", function()
    local buf = scratch_with { "ping" }

    assert.is_false(WS.send())

    assert.are.same({ "ping" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    assert.are.equal(0, #connections)
    assert.are.equal(0, #DB.global_data.responses)
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A connection error shows an error connecting to the WebSocket
  it("shows Error connecting to WS in the message area when the connection fails", function()
    D.run { "WS wss://unreachable.example.com" }

    connections[1].opts.stderr(nil, "Failed to resolve host\n")
    vim.wait(1000, function()
      ---@param m string
      return vim.iter(D.messages):any(function(m)
        return m:find("Error connecting to WS", 1, true) ~= nil
      end)
    end, 5)

    ---@param m string
    assert.is_true(vim.iter(D.messages):any(function(m)
      return m:find("Error connecting to WS", 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A missing websocat logs a command not found message
  it("logs Websocat command not found when websocat is not installed", function()
    stub(vim.fn, "executable", function(name)
      return name == "websocat" and 0 or 1
    end)

    D.run { "WS wss://echo.example.com" }

    assert.are.equal(0, #connections)
    ---@param m string
    assert.is_true(vim.iter(D.messages):any(function(m)
      return m:find("Websocat command not found", 1, true) ~= nil
    end))
  end)
end)
