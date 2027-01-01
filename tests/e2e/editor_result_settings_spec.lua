-- End-to-end examples for editor-result-settings.feature. Each test runs a request with the real curl against a loopback
-- server, then reads what the result window, its winbar, the icons, the report and the footer show. The verbose view
-- and the TLS handshake lines come from a real curl run against a TLS terminator that a real node process runs.
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local S = require("e2e.script_helper")
local SUP = require("e2e.editor_result_support")
local helper = require("e2e.helper")
local http_support = require("e2e.http_support")
local kulala = require("kulala")

---Returns the syntax groups at the first line that shows text: its own name, then the name it resolves to.
---@param buf integer
---@param text string
---@return string[]
local function syntax_at(buf, text)
  local lnum, col
  for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    col = line:find(text, 1, true)
    if col then
      lnum = i
      break
    end
  end
  assert.is_truthy(lnum, "no line shows " .. text)
  return vim.api.nvim_buf_call(buf, function()
    local id = vim.fn.synID(assert(lnum), assert(col), 1)
    return { vim.fn.synIDattr(id, "name"), vim.fn.synIDattr(vim.fn.synIDtrans(id), "name") }
  end)
end

---Runs the request in the current buffer, and returns once the plugin shows its response.
local function run_and_show()
  local before = #DB.global_data.responses
  kulala.run()
  helper.wait_for_response(before)
end

local REQUEST_LINE = "GET "

describe("end-to-end: result window display options", function()
  local server, scratch, tls, tls_dir, saved_news

  before_each(function()
    saved_news = DB.settings.news_ver
    DB.settings.news_ver = GLOBALS.VERSION -- no update footer unless a test upgrades
  end)

  after_each(function()
    SUP.close_floats()
    helper.finish(server, scratch)
    if tls then tls.stop() end
    if tls_dir then vim.fn.delete(tls_dir, "rf") end
    DB.settings.news_ver = saved_news
    server, scratch, tls, tls_dir = nil, nil, nil, nil
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Winbar shows each pane tab with its key and the navigation hints
  it("shows each pane tab with its key and the < and > navigation hints in the winbar", function()
    server = helper.start_server { ["GET /login"] = { status = 200, body = "{}" } }
    S.fresh { ui = { winbar = true } }
    scratch = helper.open_http_file { REQUEST_LINE .. server.url("/login") }

    run_and_show()

    local winbar = SUP.winbar()
    for _, key in ipairs { "(B)", "(H)", "(A)", "(V)", "(O)", "(R)", "(?)" } do
      assert.is_not_nil(winbar:find(key, 1, true), "the winbar has no " .. key .. ": " .. winbar)
    end
    assert.is_not_nil(winbar:find("<-", 1, true))
    assert.is_not_nil(winbar:find("->", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: With the winbar off the result window shows a help hint
  it("shows the ? - help hint in the result window when the winbar is off", function()
    server = helper.start_server { ["GET /login"] = { status = 200, body = "{}" } }
    S.fresh { ui = { winbar = false } }
    scratch = helper.open_http_file { REQUEST_LINE .. server.url("/login") }

    run_and_show()

    assert.is_not_nil(SUP.virtual_text(SUP.result_buf()):find("? - help", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: A default_view function draws the pane from the response
  it("lets the default_view function open its own window and draw the status line", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    local drawn_for
    S.fresh {
      ui = {
        default_view = function(response)
          drawn_for = response.response_code
          local buf = vim.api.nvim_create_buf(false, true)
          vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "status is " .. response.response_code })
          vim.api.nvim_open_win(buf, true, { relative = "editor", row = 0, col = 0, width = 40, height = 3 })
        end,
      },
    }
    scratch = helper.open_http_file { REQUEST_LINE .. server.url("/status") }

    kulala.run()
    helper.wait_for("default_view to draw the status", function()
      return drawn_for ~= nil
    end)

    assert.equal(200, drawn_for)
    assert.is_not_nil(SUP.floats_text():find("status is 200", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Report summary totals the requests and asserts when show_summary is on
  it("totals two requests and one assert in the report summary when show_summary is on", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "{}" },
      ["GET /two"] = { status = 200, body = "{}" },
    }
    S.fresh { ui = { report = { show_summary = true } } }
    scratch = helper.open_http_file {
      REQUEST_LINE .. server.url("/one"),
      "",
      "> {%",
      "-- lua",
      "client.assert.is_true(true, 'one')",
      "%}",
      "",
      "###",
      REQUEST_LINE .. server.url("/two"),
    }

    kulala.run_all()
    S.wait_settled(2)
    helper.wait_for("the assert to be counted in the report", function()
      return SUP.report_row(S.report_text(), "Asserts")[2] == "1"
    end)

    local text = S.report_text()
    assert.equal("2", SUP.report_row(text, "Requests")[2])
    assert.equal("1", SUP.report_row(text, "Asserts")[2])
  end)

  local REPORT_ROWS = {
    { option = "show_script_output", value = true, kind = "script", text = "Test Script Output 1", shown = true },
    { option = "show_script_output", value = false, kind = "script", text = "Test Script Output 1", shown = false },
    { option = "show_asserts_output", value = true, kind = "assert", text = "Failed check", shown = true },
    { option = "show_asserts_output", value = false, kind = "assert", text = "Failed check", shown = false },
  }

  for _, row in ipairs(REPORT_ROWS) do
    -- @scenario specs/behaviours/editor-result-settings.feature: Report options show or hide script and assert output
    it(
      ("report option %s set to %s %s the %s output"):format(
        row.option,
        tostring(row.value),
        row.shown and "shows" or "hides",
        row.kind
      ),
      function()
        server = helper.start_server { ["GET /one"] = { status = 200, body = "{}" } }
        S.fresh { ui = { report = { [row.option] = row.value } } }
        scratch = helper.open_http_file {
          REQUEST_LINE .. server.url("/one"),
          "",
          "> {%",
          "-- lua",
          "client.log('Test Script Output 1')",
          "client.assert.is_true(false, 'Failed check')",
          "%}",
        }

        kulala.run()
        S.wait_settled(1)

        assert.equal(row.shown, S.report_text():find(row.text, 1, true) ~= nil)
      end
    )
  end

  local DISPLAY_ROWS = {
    { mode = "split", shape = "split" },
    { mode = "float", shape = "float" },
  }

  for _, row in ipairs(DISPLAY_ROWS) do
    -- @scenario specs/behaviours/editor-result-settings.feature: display_mode decides whether results open as a split or a float
    it("opens the result window as a " .. row.shape .. " when display_mode is " .. row.mode, function()
      server = helper.start_server { ["GET /request_1"] = { status = 200, body = "{}" } }
      S.fresh { ui = { display_mode = row.mode } }
      scratch = helper.open_http_file { REQUEST_LINE .. server.url("/request_1") }

      run_and_show()

      local config = vim.api.nvim_win_get_config(SUP.result_win())
      assert.equal(row.shape == "float", config.relative ~= "")
    end)
  end

  local WINDOW_ROWS = {
    {
      name = "split_direction is horizontal",
      ui = { split_direction = "horizontal" },
      check = function(win, request_win)
        local result_pos = vim.api.nvim_win_get_position(win)
        local request_pos = vim.api.nvim_win_get_position(request_win)
        assert.is_true(result_pos[1] > request_pos[1], "the result window is not below the request window")
        assert.equal(request_pos[2], result_pos[2])
      end,
    },
    {
      name = "win_opts window wrap is false",
      ui = { win_opts = { bo = {}, wo = { wrap = false } } },
      check = function(win)
        assert.is_false(vim.api.nvim_get_option_value("wrap", { win = win }))
      end,
    },
  }

  for _, row in ipairs(WINDOW_ROWS) do
    -- @scenario specs/behaviours/editor-result-settings.feature: Split and window options place and style the result window
    it("places and styles the result window when " .. row.name, function()
      server = helper.start_server { ["GET /request_1"] = { status = 200, body = "{}" } }
      S.fresh { ui = vim.tbl_extend("force", { display_mode = "split" }, row.ui) }
      scratch = helper.open_http_file { REQUEST_LINE .. server.url("/request_1") }
      local request_win = vim.api.nvim_get_current_win()

      run_and_show()

      row.check(SUP.result_win(), request_win)
    end)
  end

  -- @scenario specs/behaviours/editor-result-settings.feature: default_winbar_panes picks and orders the winbar tabs
  it("shows a headers tab followed by a body tab when default_winbar_panes lists headers before body", function()
    server = helper.start_server { ["GET /request_1"] = { status = 200, body = "{}" } }
    S.fresh { ui = { default_winbar_panes = { "headers", "body" } } }
    scratch = helper.open_http_file { REQUEST_LINE .. server.url("/request_1") }

    run_and_show()

    local winbar = SUP.winbar()
    local headers_at = winbar:find("Headers", 1, true)
    local body_at = winbar:find("Body", 1, true)
    assert.is_truthy(headers_at)
    assert.is_truthy(body_at)
    assert.is_true(headers_at < body_at)
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: winbar_labels sets the text of a winbar tab
  it("shows the body tab with the label that winbar_labels sets", function()
    server = helper.start_server { ["GET /request_1"] = { status = 200, body = "{}" } }
    S.fresh { ui = { winbar_labels = { body = "Response" } } }
    scratch = helper.open_http_file { REQUEST_LINE .. server.url("/request_1") }

    run_and_show()

    local winbar = SUP.winbar()
    assert.is_not_nil(winbar:find("Response (B)", 1, true))
    assert.is_nil(winbar:find("Body", 1, true))
  end)

  local ICON_ROWS = {
    { state = "running", during = "loading", after = "done" },
    { state = "finished with status 200", during = nil, after = "done" },
    { state = "failed with a connection error", during = nil, after = "error" },
  }

  for _, row in ipairs(ICON_ROWS) do
    -- @scenario specs/behaviours/editor-result-settings.feature: show_icons marks each request while it runs and after it ends
    it(
      "marks the request "
        .. (row.during and (row.during .. ", then ") or "")
        .. row.after
        .. " when it is "
        .. row.state,
      function()
        if row.state == "running" then
          server = helper.start_server { ["GET /slow"] = { status = 200, body = "{}", delay_ms = 1500 } }
          S.fresh { ui = { show_icons = "on_request" } }
          scratch = helper.open_http_file { REQUEST_LINE .. server.url("/slow") }
        elseif row.state == "finished with status 200" then
          server = helper.start_server { ["GET /ok"] = { status = 200, body = "{}" } }
          S.fresh { ui = { show_icons = "on_request" } }
          scratch = helper.open_http_file { REQUEST_LINE .. server.url("/ok") }
        else
          S.fresh { ui = { show_icons = "on_request" } }
          scratch = helper.open_http_file { REQUEST_LINE .. "http://127.0.0.1:1/down" }
        end
        local buf = vim.api.nvim_get_current_buf()
        local icons = require("kulala.config").get().icons.inlay

        kulala.run()
        if row.during then
          helper.wait_for("the request to reach the server", function()
            return #server.requests >= 1
          end)
          assert.is_not_nil(
            SUP.icons_of(buf):find(icons[row.during], 1, true),
            "no " .. row.during .. " mark while it runs"
          )
        end
        helper.wait_for("the " .. row.after .. " mark after it ends", function()
          return SUP.icons_of(buf):find(icons[row.after], 1, true) ~= nil
        end)
      end
    )
  end

  -- @scenario specs/behaviours/editor-result-settings.feature: disable_script_print_output hides print output from scripts
  it("keeps a script's print output in the pane but does not print it as the script runs", function()
    server = helper.start_server { ["GET /one"] = { status = 200, body = "{}" } }
    S.fresh { ui = { disable_script_print_output = true } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", '  client.log("hello");', "%}", "", REQUEST_LINE .. server.url("/one") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)
    require("kulala.ui").show_script_output()

    assert.is_not_nil(helper.result_text():find("hello", 1, true))
    assert.is_false(S.has_message("hello"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: disable_news_popup hides the update and Christmas footers
  it("shows no update or Christmas footer when disable_news_popup is on", function()
    server = helper.start_server { ["GET /request_1"] = { status = 200, body = "{}" } }
    S.fresh { ui = { disable_news_popup = true } }
    DB.settings.news_ver = "0.0.1" -- kulala was upgraded since the last start
    scratch = helper.open_http_file { REQUEST_LINE .. server.url("/request_1") }

    run_and_show()
    vim.wait(300) -- a footer, when one is drawn, follows the response

    assert.equal(-1, vim.fn.bufnr("kulala://news_footer"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: After an upgrade the footer points to g? for the changelog
  it("tells the user to press g? for the changelog after an upgrade", function()
    server = helper.start_server { ["GET /request_1"] = { status = 200, body = "{}" } }
    S.fresh { ui = { grinch_mode = true } } -- keeps the Christmas footer out whatever the date
    DB.settings.news_ver = "0.0.1" -- kulala was upgraded since the last start
    scratch = helper.open_http_file { REQUEST_LINE .. server.url("/request_1") }

    run_and_show()
    helper.wait_for("the news footer", function()
      return vim.fn.bufnr("kulala://news_footer") > 0
    end)

    local footer = table.concat(vim.api.nvim_buf_get_lines(vim.fn.bufnr("kulala://news_footer"), 0, -1, false), "\n")
    assert.is_not_nil(footer:find("Check out the latest Kulala changes with `g?`", 1, true))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Verbose view highlights connection, TLS, header and JSON key lines
  it("highlights the connection, TLS, header and JSON key lines of the verbose view", function()
    tls_dir = http_support.scratch()
    server = helper.start_server {
      ["GET /token"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"token": "abc"}' },
    }
    local pki = http_support.signed_server(tls_dir, { "api.example.com" })
    tls = http_support.start_tls(server.port, pki)
    S.fresh {
      ui = { default_view = "verbose" },
      certificates = { ["api.example.com:443"] = { cacert = pki.ca } },
      additional_curl_options = http_support.connect_to({ "api.example.com" }, tls.port),
    }
    vim.cmd("syntax enable")
    scratch = helper.open_http_file { "GET https://api.example.com/token" }

    run_and_show()

    local buf = SUP.result_buf()
    assert.equal("Comment", syntax_at(buf, "* Connecting to hostname")[2])
    assert.equal("Identifier", syntax_at(buf, "TLS handshake")[2])
    assert.equal("Statement", syntax_at(buf, "< HTTP/1.1 200 OK")[2])
    assert.equal("JSONKey", syntax_at(buf, '"token"')[1])
  end)
end)
