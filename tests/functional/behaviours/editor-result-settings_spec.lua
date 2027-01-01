-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local h = require("test_helper")
local kulala = require("kulala")
local replace = require("test_helper.replace").replace
local revert = require("test_helper.replace").revert

-- Real editor: each test opens real buffers and windows, runs requests through the stubbed curl (no network and no
-- real server), and reads what the user sees. The clock is the machine's, so no test here depends on the date.

local INLAY_NS = "kulala_inlay_hints"

local function contains(text, needle)
  return text:find(needle, 1, true) ~= nil
end

local function kulala_text()
  return h.get_buf_lines(h.get_kulala_buf()):to_string()
end

local function kulala_summary_lines(count)
  return vim.list_slice(h.get_buf_lines(h.get_kulala_buf()), 1, count)
end

-- The icons that INLAY puts beside the requests of a buffer, as text.
local function icons_of(buf)
  local icons = {}
  for _, mark in
    ipairs(vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_create_namespace(INLAY_NS), 0, -1, { details = true }))
  do
    for _, chunk in ipairs(mark[4].virt_text or {}) do
      table.insert(icons, chunk[1])
    end
  end
  return table.concat(icons, " ")
end

-- The syntax group at the first place where text is found in buf: { its name, the name it resolves to }.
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

describe("Result window display options (integration)", function()
  local curl, system, news_ver

  local function wait_for_response(count)
    system:wait(3000, function()
      return curl.requests_no >= count and h.get_kulala_buf() > 0
    end)
  end

  before_each(function()
    h.delete_all_bufs()
    news_ver = DB.settings.news_ver
    DB.settings.news_ver = GLOBALS.VERSION -- no update footer unless a test upgrades
    vim.cmd("syntax enable")

    curl = h.Curl.stub {
      ["*"] = {
        stats = '{ "response_code": 200 }',
      },
    }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
  end)

  after_each(function()
    -- a float left open by a test would take the last window from the kulala result window of the next spec
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then pcall(vim.api.nvim_win_close, win, true) end
    end
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    DB.settings.news_ver = news_ver
    pcall(function()
      revert(vim.fn, "executable")
    end)
    vim.g.kulala_selected_env = nil
    pcall(vim.api.nvim_del_augroup_by_name, "kulala_show_variable_info_text")
    CONFIG.setup()
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: A default_view function draws the pane from the response
  it("lets the default_view function open its own window and draw the status line", function()
    local drawn_for
    CONFIG.setup {
      ui = {
        default_view = function(response)
          drawn_for = response.response_code
          local buf = vim.api.nvim_create_buf(false, true)
          vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "status is " .. response.response_code })
          vim.api.nvim_open_win(buf, true, { relative = "editor", row = 0, col = 0, width = 40, height = 3 })
        end,
      },
    }
    h.create_buf({ "GET http://localhost:3001/status" }, "test.http")

    kulala.run_all()
    wait_for_response(1)
    vim.wait(2000, function()
      return drawn_for ~= nil
    end, 10)

    assert.equal(200, drawn_for)
    assert.has_string(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"), "status is 200")
    pcall(vim.api.nvim_win_close, 0, true)
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: disable_script_print_output hides print output from scripts
  it("keeps a script's print output in the pane but does not print it as the script runs", function()
    local notices = {}
    local real_notify = vim.notify
    replace(vim, "notify", function(message)
      table.insert(notices, tostring(message))
    end)
    CONFIG.setup { ui = { disable_script_print_output = true } }
    h.create_buf({ "< {%", "-- lua", "client.log('hello')", "%}", "", "GET http://localhost:3001/one" }, "test.http")

    kulala.run_all()
    wait_for_response(1)
    vim.notify = real_notify
    require("kulala.ui").show_script_output()

    assert.has_string(kulala_text(), "hello")
    assert.is_false(contains(table.concat(notices, "\n"), "hello"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Summary line shows the request name, status, duration, URL and environment
  it("shows the request name, status, duration, URL and environment in the summary line", function()
    CONFIG.setup { ui = { show_request_summary = true } }
    vim.g.kulala_selected_env = "dev"
    h.create_buf({ "# @name login", "GET http://localhost:3001/login" }, "test.http")

    kulala.run_all()
    wait_for_response(1)

    local summary = table.concat(kulala_summary_lines(4), "\n")
    assert.has_string(summary, "Name: login")
    assert.has_string(summary, "Status: 200")
    assert.is_truthy(summary:match("Duration: %d"))
    assert.has_string(summary, "URL: GET http://localhost:3001/login")
    assert.has_string(summary, "Env: dev")
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Responses above max_response_size are not shown
  it("does not show a response body above max_response_size", function()
    CONFIG.setup { ui = { max_response_size = 100 } }
    curl.stub {
      ["http://localhost:3001/large"] = { body = string.rep("x", 1000) },
    }
    h.create_buf({ "GET http://localhost:3001/large" }, "test.http")

    kulala.run()
    wait_for_response(1)

    assert.is_false(contains(kulala_text(), string.rep("x", 100)))
    assert.has_string(kulala_text(), "The size of response is >")
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Split and window options place and style the result window
  it("opens a horizontal split below the request window and turns wrap off", function()
    CONFIG.setup { ui = { display_mode = "split", split_direction = "horizontal" } }
    local request_win = vim.api.nvim_get_current_win()
    h.create_buf({ "GET http://localhost:3001/request_1" }, "test.http")

    kulala.run()
    wait_for_response(1)

    local result_pos = vim.api.nvim_win_get_position(h.get_kulala_win())
    local request_pos = vim.api.nvim_win_get_position(request_win)
    assert.is_true(result_pos[1] > request_pos[1])
    assert.equal(request_pos[2], result_pos[2])

    h.delete_all_bufs()
    CONFIG.setup { ui = { display_mode = "split", win_opts = { bo = {}, wo = { wrap = false } } } }
    h.create_buf({ "GET http://localhost:3001/request_1" }, "test.http")
    kulala.run()
    wait_for_response(1)

    assert.is_false(vim.api.nvim_get_option_value("wrap", { win = h.get_kulala_win() }))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: default_winbar_panes picks and orders the winbar tabs
  it("shows a headers tab followed by a body tab when default_winbar_panes lists headers before body", function()
    CONFIG.setup { ui = { default_winbar_panes = { "headers", "body" } } }
    h.create_buf({ "GET http://localhost:3001/request_1" }, "test.http")

    kulala.run()
    wait_for_response(1)

    local winbar = vim.api.nvim_get_option_value("winbar", { win = h.get_kulala_win() })
    local headers_at = winbar:find("Headers", 1, true)
    local body_at = winbar:find("Body", 1, true)
    assert.is_truthy(headers_at)
    assert.is_truthy(body_at)
    assert.is_true(headers_at < body_at)
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: winbar_labels sets the text of a winbar tab
  it("shows the body tab with the label that winbar_labels sets", function()
    CONFIG.setup { ui = { winbar_labels = { body = "Response" } } }
    h.create_buf({ "GET http://localhost:3001/request_1" }, "test.http")

    kulala.run()
    wait_for_response(1)

    local winbar = vim.api.nvim_get_option_value("winbar", { win = h.get_kulala_win() })
    assert.has_string(winbar, "Response (B)")
    assert.is_false(contains(winbar, "Body"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Float shows a variable value after the cursor rests on it
  it("shows a float with the variable name and value after the cursor rests on the variable", function()
    CONFIG.setup { ui = { show_variable_info_text = "float" } }
    require("kulala.augroups").setup()
    local buf = h.create_buf({ "@host = api.example.com", "", "GET https://{{host}}/login" }, "test.http")
    vim.bo[buf].filetype = "http"
    vim.api.nvim_win_set_cursor(0, { 3, 14 })

    vim.api.nvim_exec_autocmds("CursorMoved", {})

    local float_win
    vim.wait(2000, function()
      ---@param win integer
      float_win = vim.iter(vim.api.nvim_list_wins()):find(function(win)
        return vim.api.nvim_win_get_config(win).relative ~= ""
      end)
      return float_win ~= nil
    end, 20)

    assert.is_truthy(float_win)
    local float_text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(float_win), 0, -1, false), "\n")
    assert.has_string(float_text, "host")
    assert.has_string(float_text, "api.example.com")
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: show_icons marks each request while it runs and after it ends
  it("marks a request with the loading, done or error icon while it runs and after it ends", function()
    CONFIG.setup { ui = { show_icons = "on_request" } }
    local icons = CONFIG.get().icons.inlay
    local doc = h.create_buf({ "GET http://localhost:3001/request_1" }, "test.http")

    -- The loading mark is on screen while the stubbed curl is being called.
    local running
    system.opts.on_call = function(sys)
      running = icons_of(doc)
      curl.request(sys)
    end
    kulala.run()
    wait_for_response(1)
    assert.has_string(running, icons.loading)
    assert.has_string(icons_of(doc), icons.done)

    h.delete_all_bufs()
    curl.stub { ["http://localhost:3001/down"] = { code = 7 } }
    doc = h.create_buf({ "GET http://localhost:3001/down" }, "test.http")
    kulala.run()
    system:wait(3000, function()
      return h.get_kulala_buf() > 0
    end)
    assert.has_string(icons_of(doc), icons.error)
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: syntax_hl sets the highlight group used for variables in http files
  it("highlights the http variable {{host}} with the group that syntax_hl maps it to", function()
    CONFIG.setup { ui = { syntax_hl = { ["@variable.kulala_http"] = "String" } } }

    local group = vim.api.nvim_get_hl(0, { name = "@variable.kulala_http", link = true })

    assert.equal("String", group.link)
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: disable_news_popup hides the update and Christmas footers
  it("shows no update or Christmas footer when disable_news_popup is on", function()
    CONFIG.setup { ui = { disable_news_popup = true } }
    DB.settings.news_ver = "0.0.1"
    h.create_buf({ "GET http://localhost:3001/request_1" }, "test.http")

    kulala.run()
    wait_for_response(1)

    assert.equal(-1, vim.fn.bufnr("kulala://news_footer"))
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: After an upgrade the footer points to g? for the changelog
  it("tells the user to press g? for the changelog after an upgrade", function()
    CONFIG.setup { ui = { grinch_mode = true } } -- keeps the Christmas footer out whatever the date
    DB.settings.news_ver = "0.0.1"
    h.create_buf({ "GET http://localhost:3001/request_1" }, "test.http")

    kulala.run()
    wait_for_response(1)

    local footer = table.concat(h.get_buf_lines(vim.fn.bufnr("kulala://news_footer")), "\n")
    assert.has_string(footer, "Check out the latest Kulala changes with `g?`")
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: Verbose view highlights connection, TLS, header and JSON key lines
  it("highlights the connection, TLS, header and JSON key lines of the verbose view", function()
    CONFIG.setup { ui = { default_view = "verbose" } }
    curl.stub {
      ["http://localhost:3001/request_1"] = {
        headers = "HTTP/1.1 200 OK\nContent-Type: application/json\n",
        body = '{"token": "abc"}',
        errors = table.concat({
          "* Connected to localhost port 3001",
          "* TLSv1.3 (OUT), TLS handshake, Client hello (1):",
          "> GET /request_1 HTTP/1.1",
          "< HTTP/1.1 200 OK",
        }, "\n"),
      },
    }
    h.create_buf({ "GET http://localhost:3001/request_1" }, "test.http")

    kulala.run()
    wait_for_response(1)

    local buf = h.get_kulala_buf()
    assert.equal("Comment", syntax_at(buf, "* Connected to localhost")[2])
    assert.equal("JSONKey", syntax_at(buf, '"token"')[1])
    assert.equal("Statement", syntax_at(buf, "< HTTP/1.1 200 OK")[2])
    assert.equal("Identifier", syntax_at(buf, "* TLSv1.3")[2])
  end)

  -- @scenario specs/behaviours/editor-result-settings.feature: gRPC error view highlights the ERROR label and the Code, Message and Details keys
  it("highlights the ERROR label with Error and the Code, Message and Details keys with WarningMsg", function()
    stub(vim.fn, "executable", function()
      return 1
    end)
    system.reset()
    system = h.System.stub({ "grpcurl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
    CONFIG.setup { ui = { default_view = "verbose" } }
    curl.stub {
      ["*"] = {
        code = 1,
        errors = "ERROR:\n  Code: NotFound\n  Message: no such method\n  Details:\n",
      },
    }
    h.create_buf({ "GRPC localhost:50051 helloworld.Greeter/SayHello" }, "test.http")

    kulala.run()
    wait_for_response(1)

    local buf = h.get_kulala_buf()
    assert.equal("Error", syntax_at(buf, "ERROR:")[2])
    assert.equal("WarningMsg", syntax_at(buf, "Code: NotFound")[2])
    assert.equal("WarningMsg", syntax_at(buf, "Message: no such method")[2])
    assert.equal("WarningMsg", syntax_at(buf, "Details:")[2])
  end)
end)
