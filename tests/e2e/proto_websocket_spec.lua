-- End-to-end examples for proto-websocket.feature, the row that needs no websocat binary. The test points websocat_path at a
-- program that does not exist, so the plugin reports it as not found.
local GLOBALS = require("kulala.globals")
local P = require("e2e.proto_helper")
local WS = require("kulala.cmd.websocket")
local helper = require("e2e.helper")

describe("end-to-end: WebSocket requests", function()
  local scratch

  before_each(function()
    helper.fresh_state { websocat_path = "/var/tmp/kn14/no-such-websocat" }
  end)

  after_each(function()
    helper.finish(nil, scratch)
    P.restore_prints()
    scratch = nil
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: A missing websocat logs a command not found message
  it("logs that websocat is not found when a WS request is run", function()
    scratch = P.open_request { "WS ws://127.0.0.1:" .. P.free_port() .. "/chat", "{}" }

    local mark = P.mark()
    require("kulala").run()

    P.wait_message("Websocat command not found: /var/tmp/kn14/no-such-websocat", mark)
  end)

  -- @scenario specs/behaviours/proto-websocket.feature: Sending a message with no open connection does nothing and shows nothing
  it("sends nothing and shows nothing when Enter is pressed in the WebSocket window with no connection open", function()
    scratch = P.open_request { "WS ws://127.0.0.1:" .. P.free_port() .. "/chat", "{}" }
    local mark = P.mark()
    require("kulala").run()
    P.wait_message("Websocat command not found", mark)
    helper.wait_for("the WebSocket window to show the response", function()
      return vim.fn.bufnr(GLOBALS.UI_ID) > 0
    end)
    helper.wait_for_settle()
    assert.is_nil(WS.connection)

    vim.api.nvim_set_current_win(vim.fn.bufwinid(vim.fn.bufnr(GLOBALS.UI_ID)))
    local shown = helper.result_text()
    local notices = helper.record_log()
    vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
    helper.restore_log()

    assert.is_nil(WS.connection)
    assert.are.equal(shown, helper.result_text())
    assert.are.same({}, notices)
  end)
end)
