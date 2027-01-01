-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local AUGROUPS = require("kulala.augroups")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOUBLES = require("unit.behaviours.doubles")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local HEALTH = require("kulala.health")
local KEYMAPS = require("kulala.config.keymaps")
local PARSER = require("kulala.config.parser")
local UI = require("kulala.ui")

-- Hermetic: requests run through the doubled curl, and the files, the clock and the random source are the shared doubles.
-- The report's time column is fixed here, because the helper refuses strftime. The result window, its winbar, footers,
-- extmarks and float windows are real in-memory editor state, created and discarded by each test. The highlight groups
-- of the syntax files are read from disk, so this level checks the filetype and the text that select them; the highlight
-- outcome is proven at integration (tests/functional/behaviours/editor-result-settings_spec.lua).

local TIME_TEXT = "10:48:12"
local SCRIPT_REQUEST = {
  "GET https://api.example.com/one",
  "",
  "> {%",
  "-- lua",
  "client.log('Test Script Output 1')",
  "client.assert.is_true(false, 'Failed check')",
  "%}",
}

local function contains(text, needle)
  return text:find(needle, 1, true) ~= nil
end

-- Puts the document in a scratch buffer, makes it current and runs the request at line_nr through the real command path,
-- the way the run key does. It waits until a response is recorded, unless opts.wait is false. Returns the document buffer.
local function run_document(lines, opts)
  opts = opts or {}
  local buf = vim.api.nvim_create_buf(false, true)
  table.insert(DOUBLES.bufs, buf)
  vim.bo[buf].filetype = "http"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_current_buf(buf)
  DB.set_current_buffer(buf)

  local responses_before = #DB.global_update().responses
  UI:open_all(opts.line or 0)
  if opts.wait ~= false then
    vim.wait(2000, function()
      return #DB.global_update().responses > responses_before
    end, 5)
  end
  return buf
end

-- Sets ui options as the user's setup does. CONFIG.set merges into ui only, and setup also copies each ui option to the
-- top level (set_legacy_options), so the keys that are set are copied the same way.
local function set_ui(opts)
  CONFIG.set { ui = opts }
  for key in pairs(opts) do
    CONFIG.options[key] = CONFIG.options.ui[key]
  end
end

local function shown_lines()
  local buf = UI.get_kulala_buffer()
  return buf and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or {}
end

local function shown_text()
  return table.concat(shown_lines(), "\n")
end

local function winbar_text()
  local buf = UI.get_kulala_buffer()
  return vim.api.nvim_get_option_value("winbar", { win = vim.fn.bufwinid(buf) })
end

local function virtual_text(buf)
  local texts = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
    for _, chunk in ipairs(mark[4].virt_text or {}) do
      table.insert(texts, chunk[1])
    end
  end
  return table.concat(texts, " ")
end

local function footer_buf()
  local buf = vim.fn.bufnr("kulala://news_footer")
  return buf > 0 and buf or nil
end

local function footer_text()
  local buf = footer_buf()
  return buf and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") or ""
end

local function close_footer()
  local buf = footer_buf()
  if buf then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
end

-- The row of a report table whose first column is the given text, split into its cells.
local function report_row(lines, first_cell)
  for _, line in ipairs(lines) do
    local cells = vim.split(vim.trim(line), "%s+")
    if cells[1] == first_cell then return cells end
  end
  return {}
end
-- Mark icons that INLAY.show places on the request line of a buffer (show_icons).
local function inlay_icons(buf)
  local ns = vim.api.nvim_create_namespace("kulala_inlay_hints")
  local icons = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    for _, chunk in ipairs(mark[4].virt_text or {}) do
      table.insert(icons, chunk[1])
    end
  end
  return table.concat(icons, " ")
end

-- The first Unix time of the day at noon, in the local zone, for a date given as text.
local function noon(date)
  return vim.fn.strptime("%Y-%m-%d %H:%M:%S", date .. " 12:00:00")
end

describe("Result window display options", function()
  local snapshot, saved_options, saved_news, base_win

  before_each(function()
    DOUBLES.install()
    snapshot = assert:snapshot()
    saved_options = vim.deepcopy(CONFIG.options)
    saved_news = DB.settings.news_ver
    base_win = vim.api.nvim_get_current_win()

    -- The helper refuses strftime; the time column of every report is fixed. The script variable files and the health
    -- report read the state directory and the machine, so they are fixed as well.
    stub(vim.fn, "strftime", function()
      return TIME_TEXT
    end)
    stub(FS, "get_request_scripts_variables_file_path", function()
      return "/unit/tmp/unit/request-variables.json"
    end)
    stub(FS, "get_global_scripts_variables_file_path", function()
      return "/unit/tmp/unit/global-variables.json"
    end)
    stub(HEALTH, "check", function() end)
    -- The real delete clears the assert output of the previous request; the shared double does not, so it is cleared here.
    stub(FS, "delete_request_scripts_files", function()
      DOUBLES.files[GLOBALS.ASSERT_OUTPUT_FILE] = nil
    end)

    -- The defaults as setup leaves them: the ui options are also at the top level.
    CONFIG.options = vim.tbl_deep_extend("keep", CONFIG.options, CONFIG.options.ui)
    CONFIG.set { initialized = true }
    DB.settings.news_ver = GLOBALS.VERSION -- no update footer unless a test upgrades
  end)

  after_each(function()
    close_footer()
    local kulala = UI.get_kulala_buffer()
    if kulala then pcall(vim.api.nvim_buf_delete, kulala, { force = true }) end
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= base_win then pcall(vim.api.nvim_win_close, win, true) end
    end
    pcall(vim.api.nvim_del_augroup_by_name, "kulala_show_variable_info_text")
    pcall(vim.api.nvim_del_augroup_by_name, "Kulala filetype setup")
    DOUBLES.reset()
    snapshot:revert()
    DB.settings.news_ver = saved_news
    CONFIG.options = saved_options
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Winbar shows each pane tab with its key and the navigation hints
  it("shows each winbar tab with its key and the navigation hints", function()
    set_ui { winbar = true, default_winbar_panes = { "body", "report", "help" } }

    run_document { "GET https://api.example.com/login" }

    assert.is_true(contains(winbar_text(), "Body (B)"))
    assert.is_true(contains(winbar_text(), "Report (R)"))
    assert.is_true(contains(winbar_text(), "Help (?)"))
    assert.is_true(contains(winbar_text(), "<- [ ] ->"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: With the winbar off the result window shows a help hint
  it("shows the help hint in place of the winbar when the winbar is off", function()
    set_ui { winbar = false }

    run_document { "GET https://api.example.com/login" }

    assert.is_true(contains(virtual_text(UI.get_kulala_buffer()), "? - help"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Summary line shows the request name, status, duration, URL and environment
  it("shows the request name, status, duration, URL and environment in the summary line", function()
    vim.g.kulala_selected_env = "dev"

    run_document { "# @name login", "GET http://localhost:3001/login" }

    local summary = table.concat(vim.list_slice(shown_lines(), 1, 4), "\n")
    assert.equal(true, contains(summary, "Name: login"), summary)
    assert.is_true(contains(summary, "Status: 200"))
    assert.is_truthy(summary:match("Duration: %d"))
    assert.is_true(contains(summary, "URL: GET http://localhost:3001/login"))
    assert.is_true(contains(summary, "Env: dev"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: A default_view function draws the pane from the response
  it("lets the default_view function open its own window and draw the status line", function()
    local drawn_for
    set_ui {
      default_view = function(response)
        drawn_for = response.response_code
        local buf = vim.api.nvim_create_buf(false, true)
        table.insert(DOUBLES.bufs, buf)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "status is " .. response.response_code })
        vim.api.nvim_open_win(buf, true, { relative = "editor", row = 0, col = 0, width = 40, height = 3 })
      end,
    }
    DOUBLES.replies["*"] = { headers = "HTTP/1.1 200 OK\n", body = "{}", stats = '{ "response_code": 200 }' }

    run_document { "GET https://api.example.com/status" }

    assert.equal(200, drawn_for)
    assert.is_true(contains(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"), "status is 200"))
    pcall(vim.api.nvim_win_close, 0, true)
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: default_view picks the pane shown after each request
  it("shows the headers pane after each request when default_view is headers", function()
    set_ui { default_view = "headers" }
    DOUBLES.replies["*"] = { headers = "HTTP/1.1 200 OK\nContent-Type: application/json\n", body = '{"ok": true}' }

    run_document { "GET https://api.example.com/login" }

    assert.is_true(contains(shown_text(), "Content-Type: application/json"))
    assert.is_false(contains(shown_text(), '"ok": true'))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Report pane lists line, URL, status, time and duration for each request
  it("lists the line, URL, status, time and duration of each request in the report pane", function()
    DOUBLES.run { "GET https://api.example.com/one", "", "###", "", "GET https://api.example.com/two" }

    UI.show_report()

    local responses = DB.global_update().responses
    local first = report_row(shown_lines(), tostring(responses[1].line))
    local second = report_row(shown_lines(), tostring(responses[2].line))
    assert.is_true(vim.tbl_contains(first, "https://api.example.com/one"))
    assert.is_true(vim.tbl_contains(first, "200"))
    assert.is_true(vim.tbl_contains(first, TIME_TEXT))
    assert.is_true(vim.tbl_contains(first, "0.00"))
    assert.is_true(vim.tbl_contains(second, "https://api.example.com/two"))
    assert.is_true(vim.tbl_contains(second, "200"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Report summary totals the requests and asserts when show_summary is on
  it("totals the requests and the asserts in the report summary when show_summary is on", function()
    set_ui { report = { show_summary = true } }
    DOUBLES.run {
      "GET https://api.example.com/one",
      "",
      "> {%",
      "-- lua",
      "client.assert.is_true(true, 'one')",
      "%}",
      "",
      "###",
      "GET https://api.example.com/two",
    }

    UI.show_report()

    assert.same("2", report_row(shown_lines(), "Requests")[2])
    assert.same("1", report_row(shown_lines(), "Asserts")[2])
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: disable_script_print_output hides print output from scripts
  it("keeps a script's print output in the pane but does not print it as the script runs", function()
    local Logger = require("kulala.logger")
    local printed = {}
    stub(Logger, "info", function(message)
      table.insert(printed, tostring(message))
    end)
    set_ui { disable_script_print_output = true }

    run_document { "< {%", "-- lua", "client.log('hello')", "%}", "", "GET https://api.example.com/one" }
    UI.show_script_output()

    assert.is_true(contains(shown_text(), "hello"))
    assert.is_false(contains(table.concat(printed, "\n"), "hello"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Report options show or hide script and assert output
  it("shows or hides the script output and the assert output as the report options say", function()
    DOUBLES.run { unpack(SCRIPT_REQUEST) }
    local rows = {
      { option = "show_script_output", value = true, text = "Test Script Output 1", shown = true },
      { option = "show_script_output", value = false, text = "Test Script Output 1", shown = false },
      { option = "show_asserts_output", value = true, text = "Failed check", shown = true },
      { option = "show_asserts_output", value = false, text = "Failed check", shown = false },
    }

    for _, row in ipairs(rows) do
      set_ui { report = { [row.option] = row.value } }
      UI.show_report()

      assert.equal(row.shown, contains(shown_text(), row.text), row.option .. "=" .. tostring(row.value))
    end
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Responses above max_response_size are not shown
  it("does not show a response body above max_response_size", function()
    set_ui { max_response_size = 100 }
    DOUBLES.replies["https://api.example.com/large"] = { body = string.rep("x", 1000) }

    run_document { "GET https://api.example.com/large" }

    assert.is_false(contains(shown_text(), string.rep("x", 100)))
    assert.is_true(contains(shown_text(), "The size of response is >"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: display_mode decides whether results open as a split or a float
  it("opens the result window as a split or a float as display_mode says", function()
    local rows = { { mode = "split", relative = "" }, { mode = "float", relative = "editor" } }

    for _, row in ipairs(rows) do
      set_ui { display_mode = row.mode }
      run_document { "GET https://api.example.com/login" }

      local win = vim.fn.bufwinid(UI.get_kulala_buffer())
      assert.equal(row.relative, vim.api.nvim_win_get_config(win).relative, row.mode)
      UI.close_kulala_buffer()
    end
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Split and window options place and style the result window
  it("places the split below and turns wrap off as the split and window options say", function()
    set_ui { display_mode = "split", split_direction = "horizontal" }
    local request_win = vim.api.nvim_get_current_win()
    run_document { "GET https://api.example.com/login" }
    local result_pos = vim.api.nvim_win_get_position(vim.fn.bufwinid(UI.get_kulala_buffer()))
    local request_pos = vim.api.nvim_win_get_position(request_win)
    assert.is_true(result_pos[1] > request_pos[1])
    assert.equal(request_pos[2], result_pos[2])
    UI.close_kulala_buffer()

    set_ui { display_mode = "split", win_opts = { bo = {}, wo = { wrap = false } } }
    run_document { "GET https://api.example.com/login" }
    assert.is_false(vim.api.nvim_get_option_value("wrap", { win = vim.fn.bufwinid(UI.get_kulala_buffer()) }))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: default_winbar_panes picks and orders the winbar tabs
  it("shows the headers tab before the body tab when default_winbar_panes lists them in that order", function()
    set_ui { default_winbar_panes = { "headers", "body" } }

    run_document { "GET https://api.example.com/login" }

    local headers_at = winbar_text():find("Headers", 1, true)
    local body_at = winbar_text():find("Body", 1, true)
    assert.is_truthy(headers_at)
    assert.is_truthy(body_at)
    assert.is_true(headers_at < body_at)
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: winbar_labels sets the text of a winbar tab
  it("shows the body tab with the label that winbar_labels sets", function()
    set_ui { winbar_labels = { body = "Response" } }

    run_document { "GET https://api.example.com/login" }

    assert.is_true(contains(winbar_text(), "Response (B)"))
    assert.is_false(contains(winbar_text(), "Body"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Float shows a variable value after the cursor rests on it
  it("shows a float with the variable name and value after the cursor rests on the variable", function()
    set_ui { show_variable_info_text = "float" }
    stub(vim.fn, "timer_start", function(_, callback)
      callback()
      return 1
    end)
    AUGROUPS.setup()

    local buf = vim.api.nvim_create_buf(false, true)
    table.insert(DOUBLES.bufs, buf)
    vim.api.nvim_set_current_buf(buf)
    DB.set_current_buffer(buf)
    vim.bo[buf].filetype = "http"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "@host = api.example.com", "", "GET https://{{host}}/login" })
    vim.api.nvim_win_set_cursor(0, { 3, 14 })

    vim.api.nvim_exec_autocmds("CursorMoved", {})
    vim.wait(1000, function()
      ---@param win integer
      return vim.iter(vim.api.nvim_list_wins()):any(function(win)
        return vim.api.nvim_win_get_config(win).relative ~= ""
      end)
    end, 5)

    local float_text
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        float_text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
        break
      end
    end

    assert.is_truthy(float_text)
    assert.is_true(contains(float_text, "host"))
    assert.is_true(contains(float_text, "api.example.com"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: show_icons marks each request while it runs and after it ends
  it("marks a request with the loading, done or error icon while it runs and after it ends", function()
    set_ui { show_icons = "on_request" }
    local icons = CONFIG.options.icons.inlay

    local system = stub(vim, "system", function()
      return {
        wait = function()
          return { code = 0, stdout = "", stderr = "" }
        end,
      }
    end)
    run_document({ "GET https://api.example.com/login" }, { wait = false })
    assert.is_true(contains(inlay_icons(vim.api.nvim_get_current_buf()), icons.loading))
    system:revert()

    DOUBLES.replies["*"] = { code = 0 }
    local done_buf = run_document { "GET https://api.example.com/login" }
    assert.is_true(contains(inlay_icons(done_buf), icons.done))

    DOUBLES.replies["*"] = { code = 7 }
    local failed_buf = run_document { "GET https://api.example.com/login" }
    assert.is_true(contains(inlay_icons(failed_buf), icons.error))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: syntax_hl sets the highlight group used for variables in http files
  it("links the highlight group of http variables to the group that syntax_hl names", function()
    stub(PARSER, "set_kulala_parser")
    stub(KEYMAPS, "setup_global_keymaps", function()
      return {}, {}
    end)

    CONFIG.setup { lsp = { enable = false }, ui = { syntax_hl = { ["@variable.kulala_http"] = "String" } } }

    local group = vim.api.nvim_get_hl(0, { name = "@variable.kulala_http", link = true })
    assert.equal("String", group.link)
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: disable_news_popup hides the update and Christmas footers
  it("shows no update or Christmas footer when disable_news_popup is on", function()
    set_ui { disable_news_popup = true }
    DB.settings.news_ver = "0.0.1"
    DOUBLES.now = noon("2026-12-20")

    run_document { "GET https://api.example.com/login" }

    assert.is_nil(footer_buf())
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: After an upgrade the footer points to g? for the changelog
  it("tells the user to press g? for the changelog after an upgrade", function()
    DB.settings.news_ver = "0.0.1"

    run_document { "GET https://api.example.com/login" }

    assert.is_truthy(footer_buf())
    assert.is_true(contains(footer_text(), "Check out the latest Kulala changes with `g?`"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Christmas footer shows from December 15 to January 15 unless grinch mode is on
  it("shows the Christmas footer from December 15 to January 15 unless grinch mode is on", function()
    -- The Christmas message picks one of its lines at random; the first line is picked here.
    stub(math, "random", function()
      return 1
    end)
    local rows = {
      { grinch = false, date = "2026-12-14", shown = false },
      { grinch = false, date = "2026-12-15", shown = true },
      { grinch = false, date = "2027-01-15", shown = true },
      { grinch = false, date = "2027-01-16", shown = false },
      { grinch = true, date = "2026-12-25", shown = false },
    }

    for _, row in ipairs(rows) do
      set_ui { grinch_mode = row.grinch }
      DOUBLES.now = noon(row.date)
      close_footer()

      run_document { "GET https://api.example.com/login" }

      assert.equal(row.shown, footer_buf() ~= nil, row.date .. " grinch=" .. tostring(row.grinch))
      UI.close_kulala_buffer()
    end
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Verbose view highlights connection, TLS, header and JSON key lines
  it("shows the verbose lines of connection, TLS, header and JSON key in the verbose view", function()
    DOUBLES.replies["*"] = { headers = "HTTP/1.1 200 OK\nContent-Type: application/json\n", body = '{"token": "abc"}' }
    run_document { "GET https://api.example.com/login" }
    UI.get_current_response().errors = table.concat({
      "* Connected to api.example.com port 443",
      "* TLSv1.3 (OUT), TLS handshake, Client hello (1):",
      "> GET /login HTTP/1.1",
      "< HTTP/1.1 200 OK",
    }, "\n")

    UI.show_verbose()

    local buf = UI.get_kulala_buffer()
    assert.is_true(contains(vim.bo[buf].filetype, "kulala_verbose_result"))
    assert.is_true(contains(shown_text(), "* Connected to api.example.com port 443"))
    assert.is_true(contains(shown_text(), "* TLSv1.3 (OUT), TLS handshake, Client hello (1):"))
    assert.is_true(contains(shown_text(), "< HTTP/1.1 200 OK"))
    assert.is_true(contains(shown_text(), '"token": "abc"'))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: gRPC error view highlights the ERROR label and the Code, Message and Details keys
  it("shows the ERROR label and the Code, Message and Details keys of a gRPC error", function()
    run_document { "GET https://api.example.com/login" }
    local response = UI.get_current_response()
    response.headers = "content-type: kulala/grpc_error"
    response.errors = "ERROR:\n  Code: NotFound\n  Message: no such method\n  Details:\n"

    UI.show_verbose()

    assert.is_true(contains(vim.bo[UI.get_kulala_buffer()].filetype, "kulala_grpc_error"))
    assert.is_true(contains(shown_text(), "ERROR:"))
    assert.is_true(contains(shown_text(), "Code: NotFound"))
    assert.is_true(contains(shown_text(), "Message: no such method"))
    assert.is_true(contains(shown_text(), "Details:"))
  end)
end)
