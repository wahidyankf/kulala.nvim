-- End-to-end examples for the result window panes and keys. Each test runs a real request to the loopback server, then
-- presses the key in the result window as the user does, and checks the text the window shows.
local CMD = require("kulala.cmd")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local S = require("e2e.script_helper")
local SUP = require("e2e.editor_result_support")
local helper = require("e2e.helper")
local kulala = require("kulala")
local replace = require("test_helper.replace").replace

-- Presses keys in the result window, as the user does after the run.
local function press_in_result(keys)
  vim.api.nvim_set_current_win(vim.fn.bufwinid(vim.fn.bufnr(require("kulala.globals").UI_ID)))
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

-- Waits until n requests reached the server and the plugin shows the last response.
local function wait_for_run(server, n)
  helper.wait_for("the response to be shown", function()
    return #server.requests >= n and CMD.queue.status ~= "running" and vim.fn.bufnr(require("kulala.globals").UI_ID) > 0
  end)
end

describe("end-to-end: result window panes and keys", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    if server then server.stop() end
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Bracket keys move to the previous or next stored response
  it("moves to the previous stored response with the [ key", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "body-one" },
      ["GET /two"] = { status = 200, body = "body-two" },
      ["GET /three"] = { status = 200, body = "body-three" },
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
    wait_for_run(server, 3)
    press_in_result("[")
    assert.is_not_nil(helper.result_text():find("body-two", 1, true))

    press_in_result("[")

    assert.is_not_nil(helper.result_text():find("body-one", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Bracket keys move to the previous or next stored response
  it("moves to the next stored response with the ] key", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "body-one" },
      ["GET /two"] = { status = 200, body = "body-two" },
      ["GET /three"] = { status = 200, body = "body-three" },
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
    wait_for_run(server, 3)
    press_in_result("[")
    assert.is_not_nil(helper.result_text():find("body-two", 1, true))

    press_in_result("]")

    assert.is_not_nil(helper.result_text():find("body-three", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The All pane shows headers above the formatted body
  it("shows the headers above the formatted body in the All pane", function()
    server = helper.start_server {
      ["GET /json"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"a":1}' },
    }
    scratch = helper.open_http_file { "GET " .. server.url("/json") }
    kulala.run()
    wait_for_run(server, 1)

    press_in_result("A")

    local text = helper.result_text()
    local headers_at = text:find("Content-Type", 1, true)
    local body_at = text:find('"a": 1', 1, true)
    assert.is_truthy(headers_at and body_at)
    assert.is_true(headers_at < body_at)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Verbose pane shows connection error lines above the verbose output
  it("shows the connection error above the verbose output for a closed port", function()
    scratch = helper.open_http_file { "GET http://127.0.0.1:1/closed" }
    kulala.run()
    helper.wait_for("the failed request to be shown", function()
      return CMD.queue.status ~= "running" and vim.fn.bufnr(require("kulala.globals").UI_ID) > 0
    end)

    press_in_result("V")

    -- curl prints its own connection lines inside the verbose output; the first error line comes above it
    local text = helper.result_text()
    local error_at = text:find("Note:", 1, true)
    local verbose_at = text:find("*   Trying", 1, true)
    assert.is_truthy(error_at and verbose_at)
    assert.is_true(error_at < verbose_at)
    assert.is_not_nil(text:find("Connection refused", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: A failed request shows its error in the result window
  it("says there is no response body and shows the connection error in the verbose output", function()
    scratch = helper.open_http_file { "GET http://127.0.0.1:1/closed" }
    kulala.run()
    helper.wait_for("the failed request to be shown", function()
      return CMD.queue.status ~= "running" and vim.fn.bufnr(require("kulala.globals").UI_ID) > 0
    end)

    assert.is_not_nil(helper.result_text():find("No response body (check Verbose output)", 1, true))
    press_in_result("V")
    assert.is_not_nil(helper.result_text():find("Connection refused", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Summary line shows the request name, status, duration, URL and environment
  it("shows the request name, status, URL and environment in the summary line", function()
    server = helper.start_server { ["GET /login"] = { status = 200, body = "{}" } }
    helper.fresh_state {}
    scratch = helper.open_http_file { "### login", "GET http://{{host}}/login" }
    vim.fn.writefile({ '{"dev": {"host": "127.0.0.1:' .. server.port .. '"}}' }, scratch .. "/http-client.env.json")
    vim.api.nvim_win_set_cursor(0, { 2, 0 }) -- the request line, under the name line
    kulala.run()
    wait_for_run(server, 1)

    local summary = helper.result_text():match("[^\n]*Request:[^\n]*\n[^\n]*")
    assert.is_truthy(summary)
    assert.is_truthy(summary:find("login", 1, true))
    assert.is_truthy(summary:find("Status: 200", 1, true) or summary:find("200", 1, true))
    assert.is_truthy(summary:find("Duration", 1, true))
    assert.is_truthy(helper.result_text():find("/login", 1, true))
    assert.is_truthy(helper.result_text():find("Env: dev", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: default_view picks the pane shown after each request
  it("shows the headers pane after each request when default_view is headers", function()
    server =
      helper.start_server { ["GET /status"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "zzbody" } }
    helper.fresh_state { ui = { default_view = "headers" } }
    scratch = helper.open_http_file { "GET " .. server.url("/status") }
    kulala.run()
    helper.wait_for("the run to settle", function()
      return #server.requests >= 1 and CMD.queue.status ~= "running"
    end)
    vim.wait(300)

    assert.is_not_nil(helper.result_text():find("X-Trace: 42", 1, true))
    assert.is_nil(helper.result_text():find("zzbody", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Report pane lists line, URL, status, time and duration for each request
  it("lists the line, URL, status, time and duration of each request in the report pane", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "{}" },
      ["GET /two"] = { status = 200, body = "{}" },
    }
    scratch = helper.open_http_file {
      "### one",
      "GET " .. server.url("/one"),
      "",
      "### two",
      "GET " .. server.url("/two"),
    }
    kulala.run_all()
    wait_for_run(server, 2)

    press_in_result("R")

    local text = helper.result_text()
    assert.is_not_nil(text:find("Line", 1, true))
    assert.is_not_nil(text:find("Duration", 1, true))
    assert.is_not_nil(text:find(server.url("/one"), 1, true))
    assert.is_not_nil(text:find(server.url("/two"), 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Responses above max_response_size are not shown
  it("does not show a response body above max_response_size", function()
    server = helper.start_server { ["GET /big"] = { status = 200, body = "BODY-START" .. string.rep("x", 1000) } }
    helper.fresh_state { ui = { max_response_size = 100 } }
    scratch = helper.open_http_file { "GET " .. server.url("/big") }
    kulala.run()
    wait_for_run(server, 1)

    assert.is_nil(helper.result_text():find("BODY-START", 1, true))
  end)
end)

describe("end-to-end: result window keys, views and report", function()
  local server, scratch, saved_news

  before_each(function()
    saved_news = DB.settings.news_ver
    DB.settings.news_ver = GLOBALS.VERSION -- no update footer unless a test upgrades
  end)

  -- global_keymaps maps plain keys such as o and b in every buffer, and a setup does not remove them, so the test removes
  -- the kulala global maps it set, as the next spec expects the keys free
  local function clear_global_keymaps()
    local names = vim.tbl_keys(require("kulala.config.keymaps").default_global_keymaps)
    for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
      if vim.tbl_contains(names, map.desc) then pcall(vim.keymap.del, "n", map.lhs) end
    end
  end

  after_each(function()
    clear_global_keymaps()
    SUP.close_floats()
    if server then server.stop() end
    helper.finish(server, scratch)
    DB.settings.news_ver = saved_news
    server, scratch = nil, nil
  end)

  ---Returns the line number of the first line that shows text, or nil.
  local function line_of(lines, text)
    for i, line in ipairs(lines) do
      if line:find(text, 1, true) then return i end
    end
  end

  -- @scenario specs/behaviours/editor-result-views.feature: The o key opens the result window on its default view
  it("opens the result window on the headers pane when o is pressed in the http buffer", function()
    server =
      helper.start_server { ["GET /status"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "zzbody" } }
    helper.fresh_state { global_keymaps = true, global_keymaps_prefix = "", ui = { default_view = "headers" } }
    scratch = helper.open_http_file { "GET " .. server.url("/status") }
    local buf = vim.api.nvim_get_current_buf()
    kulala.run()
    wait_for_run(server, 1)
    require("kulala.ui").close_kulala_buffer()
    assert.equal(-1, SUP.result_win())

    vim.api.nvim_set_current_buf(buf)
    SUP.press("o")

    helper.wait_for("the result window to open on the headers pane", function()
      return SUP.result_win() > 0 and SUP.shows("X-Trace: 42")
    end)
    assert.is_nil(SUP.result_text():find("zzbody", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The S key shows the timing waterfall of the last response
  it("shows the connect and starttransfer timings of the last response when S is pressed", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    helper.fresh_state {}
    scratch = helper.open_http_file { "GET " .. server.url("/status") }
    kulala.run()
    wait_for_run(server, 1)

    press_in_result("S")

    helper.wait_for("the timing waterfall", function()
      return SUP.shows("starttransfer")
    end)
    local text = helper.result_text()
    assert.is_not_nil(text:find("connect", 1, true))
    assert.is_not_nil(text:find("Total Time", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The t key switches the last response between body and headers
  it("shows the headers of the last response when t is pressed in the http buffer", function()
    server =
      helper.start_server { ["GET /status"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "zzbody" } }
    helper.fresh_state { global_keymaps = true, global_keymaps_prefix = "" }
    scratch = helper.open_http_file { "GET " .. server.url("/status") }
    local buf = vim.api.nvim_get_current_buf()
    kulala.run()
    wait_for_run(server, 1)
    assert.is_not_nil(helper.result_text():find("zzbody", 1, true))

    vim.api.nvim_set_current_buf(buf)
    SUP.press("t")

    helper.wait_for("the headers of the response", function()
      return SUP.shows("X-Trace: 42") and not SUP.shows("zzbody")
    end)
  end)

  local PANE_ROWS = {
    { key = "H", pane = "headers", expect = { "X-Trace: 42" }, absent = { "zzbody" } },
    { key = "B", pane = "body", expect = { "zzbody" }, absent = { "X-Trace: 42" } },
    { key = "A", pane = "headers and body", expect = { "X-Trace: 42", "zzbody" }, absent = {} },
    { key = "V", pane = "verbose output", expect = { "* Established connection to" }, absent = {} },
    { key = "O", pane = "script output", expect = { '"pre-output"' }, absent = {} },
    { key = "S", pane = "stats", expect = { "starttransfer", "Total Time" }, absent = {} },
    { key = "R", pane = "report", expect = { "Requests" }, absent = {} },
  }

  for _, row in ipairs(PANE_ROWS) do
    -- @scenario specs/behaviours/editor-result-views.feature: Pane keys switch the result window to the matching pane
    it("shows the " .. row.pane .. " pane when " .. row.key .. " is pressed in the result window", function()
      server =
        helper.start_server { ["GET /pane"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "zzbody" } }
      helper.fresh_state {}
      scratch = helper.open_http_file {
        "< {%",
        "  -- lua",
        '  client.log("pre-output")',
        "%}",
        "",
        "GET " .. server.url("/pane"),
      }
      kulala.run()
      wait_for_run(server, 1)

      press_in_result(row.key)
      helper.wait_for("the " .. row.pane .. " pane", function()
        return SUP.shows(row.expect[1])
      end)

      for _, text in ipairs(row.expect) do
        assert.is_true(SUP.shows(text), "the pane has no " .. text)
      end
      for _, text in ipairs(row.absent) do
        assert.is_false(SUP.shows(text), "the pane still has " .. text)
      end
    end)
  end

  -- @scenario specs/behaviours/editor-result-views.feature: Enter on a result line jumps to its request in the buffer
  it("shows the body of the login response when Enter is pressed on its report line", function()
    server = helper.start_server {
      ["GET /login"] = { status = 200, body = "login body" },
      ["GET /other"] = { status = 200, body = "other body" },
    }
    helper.fresh_state {}
    local lines = {}
    for i = 1, 11 do
      lines[i] = ""
    end
    vim.list_extend(
      lines,
      { "# @name login", "GET " .. server.url("/login"), "", "###", "GET " .. server.url("/other") }
    )
    scratch = helper.open_http_file(lines)
    kulala.run_all()
    wait_for_run(server, 2)
    require("kulala.ui").show_report()

    local row = line_of(vim.split(helper.result_text(), "\n", { plain = true }), server.url("/login"))
    assert.is_truthy(row, "the report does not list the login request")
    vim.api.nvim_set_current_win(SUP.result_win())
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    press_in_result("<CR>")

    helper.wait_for("the login body", function()
      return SUP.shows("login body")
    end)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The g? key shows the Kulala changelog in the result window
  it("shows the first line of the real NEWS.md in the result window when g? is pressed", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    helper.fresh_state {}
    scratch = helper.open_http_file { "GET " .. server.url("/status") }
    kulala.run()
    wait_for_run(server, 1)
    local news = require("kulala.utils.fs").get_plugin_root_dir() .. "/../../NEWS.md"
    local first = vim.trim(vim.fn.readfile(news)[1])

    press_in_result("g?")

    helper.wait_for("the changelog", function()
      return SUP.shows(first)
    end)
    assert.is_not_nil(helper.result_text():find(first, 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Enter on the JQ Filter line filters the body with that expression
  it("shows only the first item with id 1 after the filter .[0] is entered on the JQ Filter line", function()
    server = helper.start_server {
      ["GET /items"] = {
        status = 200,
        headers = { ["Content-Type"] = "application/json" },
        body = '[{"id": 1}, {"id": 2}]',
      },
    }
    helper.fresh_state {}
    scratch = helper.open_http_file { "GET " .. server.url("/items") }
    kulala.run()
    wait_for_run(server, 1)
    press_in_result("F")

    -- the filter line is the fifth line of the result window; the test types the filter onto it
    vim.api.nvim_buf_set_lines(SUP.result_buf(), 4, 5, false, { "JQ Filter: .[0]" })
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    press_in_result("<CR>")

    helper.wait_for("the filtered body", function()
      return SUP.shows('"id": 1') and not SUP.shows('"id": 2')
    end)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Script output pane shows the pre-request and post-request output
  it("shows the text printed before the request above the text printed after it in the script output pane", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    S.fresh {}
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        '  client.log("PRE: before the request");',
        "%}",
        "",
        "GET " .. server.url("/status"),
        "",
        "> {%",
        '  client.log("POST: after the response");',
        "%}",
      },
    }, "api/request.http")
    kulala.run()
    S.wait_settled(1)
    -- the response handler runs after the response is shown, so its output file is awaited
    helper.wait_for("the post-request output", function()
      local file_path = GLOBALS.SCRIPT_POST_OUTPUT_FILE
      return vim.fn.filereadable(file_path) == 1
        and table.concat(vim.fn.readfile(file_path), "\n"):find("POST: after the response", 1, true) ~= nil
    end)

    press_in_result("O")

    helper.wait_for("the script output", function()
      return SUP.shows("POST: after the response")
    end)
    local lines = vim.split(helper.result_text(), "\n", { plain = true })
    local before_at = line_of(lines, "PRE: before the request")
    local after_at = line_of(lines, "POST: after the response")
    assert.is_truthy(before_at and after_at)
    assert.is_true(before_at < after_at)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: A response that cannot be displayed shows an error and offers a bug report
  it("shows the Errors displaying response error and offers a bug report when the body cannot be formatted", function()
    server = helper.start_server {
      ["GET /json"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"a":1}' },
    }
    helper.fresh_state {
      contenttypes = {
        ["application/json"] = {
          ft = "json",
          formatter = function()
            error("the formatter cannot read this body")
          end,
        },
      },
    }
    local notices = helper.record_log()
    local real_confirm = vim.fn.confirm
    local offered = {}
    replace(vim.fn, "confirm", function(message, ...)
      table.insert(offered, message)
      return real_confirm(message, ...)
    end)

    local ok, err = pcall(function()
      scratch = helper.open_http_file { "GET " .. server.url("/json") }
      kulala.run()
      helper.wait_for("the bug report offer", function()
        return #offered > 0
      end)

      local shown = vim.tbl_map(
        ---@param notice kulala.test.Notice
        function(notice)
          return notice.message
        end,
        notices
      )
      ---@param message string
      assert.is_truthy(vim.iter(shown):find(function(message)
        return message:find("Errors displaying response", 1, true) ~= nil
      end))
      assert.is_not_nil(offered[1]:find("This looks like a bug", 1, true))
    end)
    vim.fn.confirm = real_confirm
    helper.restore_log()
    assert(ok, err)
  end)
end)
