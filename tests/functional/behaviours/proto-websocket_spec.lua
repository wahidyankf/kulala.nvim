-- Integration binding for proto-websocket.feature (contract C13, integration level). Requests run through the real
-- parser, command queue, buffers, window and keymaps. The websocat process is the test_helper stub, so no websocat
-- or network is used. A key is pressed with the real mapping, and what the user sees is read back from the kulala
-- window.
---@diagnostic disable: undefined-field, redefined-local
local h = require("test_helper")
local kulala = require("kulala")
local kulala_config = require("kulala.config")

describe("WebSocket behaviours", function()
  local commands, system

  local function ui_text()
    local buf = h.get_kulala_buf()
    return buf > 0 and table.concat(h.get_buf_lines(buf), "\n") or ""
  end

  local function wait_for_ui(fragment)
    vim.wait(3000, function()
      return ui_text():find(fragment, 1, true) ~= nil
    end, 10)
  end

  -- True when the stub has recorded an event with these entries, such as a write or a kill with its signal.
  local function has_entry(first, second)
    return vim.iter(system.log):any(function(entry)
      return entry[1] == first and entry[2] == second
    end)
  end

  -- Sends the keys to the focused window as the user would, through the keymaps.
  local function press(keys)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
  end

  -- Opens a WS request in a new buffer and runs it; the connection stays open until the test ends.
  local function open_ws(url)
    h.create_buf({ "WS " .. url }, "test.http")
    kulala.run()
    wait_for_ui("Waiting for data")
  end

  -- Puts the message on a new line at the end of the kulala window, with the cursor on it.
  local function message_in_window(text)
    h.set_buf_lines(h.get_kulala_buf(), { text }, -1, -1)
    vim.api.nvim_set_current_win(h.get_kulala_win())
    h.send_keys("G")
  end

  before_each(function()
    h.delete_all_bufs()

    stub(vim.fn, "executable", function(_)
      return 1
    end)

    commands = {}
    system = h.System.stub({ "websocat" }, {
      on_call = function(sys)
        sys.async = true
        table.insert(commands, sys.args.cmd)
      end,
      write = function(_, data)
        system.add_log { "write", data }
      end,
      kill = function(_, signal)
        system.add_log { "kill", signal }
        system.add_log { "on_exit" }
        system.args.opts.on_exit(system)
      end,
      write_to = function(event, data)
        system.args.opts[event](data, data)
        system.add_log { event, data }
      end,
    })

    kulala_config.setup { default_view = "body" }
  end)

  after_each(function()
    -- close what the test left open, and let the scheduled exit callbacks run before the buffers go
    local ws = require("kulala.cmd.websocket")
    if ws.is_active() then ws.close() end
    vim.wait(200, function()
      return false
    end, 10)
    h.delete_all_bufs()
    system.reset()
    ws.connection = nil
    vim.fn.executable:revert()
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: Enter or Shift-Enter sends the message in the buffer
  it("sends the message on the current line when Enter is pressed", function()
    open_ws("wss://echo.websocket.org")
    message_in_window("ping")

    press("<CR>")
    vim.wait(3000, function()
      return has_entry("write", "ping\n")
    end, 10)

    assert.is_true(has_entry("write", "ping\n"))
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: Enter or Shift-Enter sends the message in the buffer
  it("sends the message in the visual selection when Shift-Enter is pressed", function()
    open_ws("wss://echo.websocket.org")
    message_in_window("ping")

    -- "V" is the Show verbose key of the kulala window, so the selection is made charwise: "ve" selects the word
    press("ve")
    press("<S-CR>")
    vim.wait(3000, function()
      return has_entry("write", "ping\n")
    end, 10)

    assert.is_true(has_entry("write", "ping\n"))
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: Ctrl-C closes the WebSocket connection
  it("closes the connection when Ctrl-C is pressed", function()
    open_ws("wss://echo.websocket.org")
    vim.api.nvim_set_current_win(h.get_kulala_win())

    press("<C-c>")
    vim.wait(3000, function()
      return has_entry("kill", 15)
    end, 10)
    wait_for_ui("Connection closed")

    assert.is_true(has_entry("kill", 15))
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A closed connection shows Connection closed with code -1
  it("shows Connection closed and Code: -1 when the server closes the connection", function()
    open_ws("wss://echo.websocket.org")

    -- the server closes the connection: the process exits without a kill from the client
    system.args.on_exit(system)
    wait_for_ui("Connection closed")

    assert.has_string(ui_text(), "Connection closed")
    assert.has_string(ui_text(), "Code: -1")
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A new WS request closes the connection that is already open
  it("closes the open connection and opens the new one when another WS request runs", function()
    open_ws("wss://echo.websocket.org")

    h.create_buf({ "WS wss://echo.websocket.org/other" }, "other.http")
    kulala.run()
    vim.wait(3000, function()
      return #commands == 2
    end, 10)

    assert.are.equal(2, #commands)
    assert.are.same({ "websocat", "wss://echo.websocket.org/other" }, commands[2])
    assert.is_true(has_entry("kill", 15))
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: Sending a message with no open connection does nothing and shows nothing
  it("sends nothing and shows nothing when Enter is pressed with no connection open", function()
    open_ws("wss://echo.websocket.org")
    vim.api.nvim_set_current_win(h.get_kulala_win())
    press("<C-c>")
    vim.wait(3000, function()
      return has_entry("kill", 15)
    end, 10)
    wait_for_ui("Connection closed")
    message_in_window("ping")
    local lines_before = table.concat(h.get_buf_lines(h.get_kulala_buf()), "\n")
    local writes_before = #vim.iter(system.log):totable()

    press("<CR>")
    vim.wait(300, function()
      return false
    end, 10)

    assert.are.equal(lines_before, table.concat(h.get_buf_lines(h.get_kulala_buf()), "\n"))
    assert.are.equal(writes_before, #vim.iter(system.log):totable())
    assert.is_false(has_entry("write", "ping\n"))
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A connection error shows an error connecting to the WebSocket
  it("shows Error connecting to WS in the message area when the connection fails", function()
    local output = h.Output.stub()
    open_ws("wss://unreachable.example.com")

    system.args.opts.stderr(nil, "Failed to resolve host\n")
    vim.wait(3000, function()
      return table.concat(output.log, "\n"):find("Error connecting to WS", 1, true) ~= nil
    end, 10)
    local shown = table.concat(output.log, "\n")
    output.reset()

    assert.has_string(shown, "Error connecting to WS")
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A missing websocat logs a command not found message
  it("logs Websocat command not found when websocat is not installed", function()
    vim.fn.executable:revert()
    stub(vim.fn, "executable", function(name)
      return name == "websocat" and 0 or 1
    end)
    local output = h.Output.stub()
    h.create_buf({ "WS wss://echo.websocket.org" }, "test.http")

    kulala.run()
    vim.wait(3000, function()
      return table.concat(output.log, "\n"):find("Websocat command not found", 1, true) ~= nil
    end, 10)
    local shown = table.concat(output.log, "\n")
    output.reset()

    assert.has_string(shown, "Websocat command not found")
  end)
end)
