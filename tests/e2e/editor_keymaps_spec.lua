-- End-to-end examples for specs/behaviours/editor-keymaps.feature. The keys are pressed the way a user presses them, in
-- this Neovim. Where a key changes a result window, the result is a real response from the loopback server, read by the
-- real curl, so the pane the window shows is the one a user would read.
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local helper = require("e2e.helper")
local kulala = require("kulala")

-- Presses keys in the current window, as the user does.
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

local function focus_result()
  vim.api.nvim_set_current_win(vim.fn.bufwinid(vim.fn.bufnr(GLOBALS.UI_ID)))
end

local function focus_request(folder)
  vim.api.nvim_set_current_win(vim.fn.bufwinid(vim.fn.bufnr(folder .. "/request.http")))
end

describe("end-to-end: keymaps and where they apply", function()
  local server, scratch
  local jar_before

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    if server then server.stop() end
    helper.finish(nil, scratch)
    server, scratch = nil, nil
    if jar_before then
      vim.fn.writefile(jar_before, GLOBALS.COOKIES_JAR_FILE)
    elseif jar_before == false then
      vim.fn.delete(GLOBALS.COOKIES_JAR_FILE)
    end
    jar_before = nil
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: The j key opens the cookies jar for editing
  it("opens the cookies jar file in a buffer when j is pressed in an http buffer", function()
    local jar = GLOBALS.COOKIES_JAR_FILE
    -- the cookies jar key is one of the global keys, which a user turns on with global_keymaps
    helper.fresh_state { global_keymaps = true }
    jar_before = vim.uv.fs_stat(jar) and vim.fn.readfile(jar) or false
    vim.fn.mkdir(vim.fs.dirname(jar), "p")
    vim.fn.writefile({ "# Netscape HTTP Cookie File", "127.0.0.1\tFALSE\t/\tFALSE\t0\tsid\tabc" }, jar)
    scratch = helper.open_http_file { "GET http://127.0.0.1:1/status" }

    -- the default keymap of "Open cookies jar" is the leader key, then R, then j
    press("<leader>Rj")

    assert.are.equal(jar, vim.api.nvim_buf_get_name(0))
    assert.is_truthy(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("sid\tabc", 1, true))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Result window keys do nothing in an http buffer
  it("leaves the result pane unchanged when H is pressed in the http buffer", function()
    server =
      helper.start_server { ["GET /ok"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "body-text" } }
    scratch = helper.open_http_file { "GET " .. server.url("/ok") }
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for_response(before)
    local shown = helper.result_text()
    assert.is_truthy(shown:find("body-text", 1, true), shown)

    focus_request(scratch)
    press("H")

    assert.are.equal(shown, helper.result_text())
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Turning off kulala_keymaps removes the result window keys
  it("leaves the result pane unchanged when H is pressed in the result window with kulala_keymaps off", function()
    helper.fresh_state { kulala_keymaps = false }
    server =
      helper.start_server { ["GET /ok"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "body-text" } }
    scratch = helper.open_http_file { "GET " .. server.url("/ok") }
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for_response(before)
    local shown = helper.result_text()

    focus_result()
    press("H")

    assert.are.equal(shown, helper.result_text())
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: kulala_keymaps_prefix puts a prefix before the result window keys
  it("shows the headers pane when kx then H is pressed in the result window", function()
    helper.fresh_state { kulala_keymaps_prefix = "kx" }
    server =
      helper.start_server { ["GET /ok"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "body-text" } }
    scratch = helper.open_http_file { "GET " .. server.url("/ok") }
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for_response(before)
    assert.is_nil(helper.result_text():find("X-Trace", 1, true))

    focus_result()
    press("kxH")

    local shown = helper.result_text()
    assert.is_truthy(shown:find("HTTP/1.1 200", 1, true), shown)
    assert.is_truthy(shown:find("X-Trace: 42", 1, true), shown)
  end)
end)
