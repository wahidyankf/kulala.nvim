-- Integration binding for editor-result-views.feature.
-- The real keymaps, buffers, windows, files and jq run on this machine. Only the curl process is replaced, so no request
-- leaves the machine. A failing connection is the stub's stderr and exit status, the connection to a closed port.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local UI = require("kulala.ui")
local h = require("test_helper")
local replace = require("test_helper.replace").replace

vim.g.mapleader = vim.g.mapleader or "\\" -- the test helper expands <leader> in every map it reads

local real_system = vim.system
local real_print = vim.print
local real_confirm = vim.fn.confirm
local saved_cwd = vim.fn.getcwd()
local dirs = {}

local HEADERS = "HTTP/1.1 200 OK\nX-Kx: yes\nContent-Type: text/plain\n\n"
local STATS = '{ "response_code": 200, "timings": [ { "name": "connect", "duration": "0.035" }, '
  .. '{ "name": "starttransfer", "duration": "0.150" } ] }'
local STATUS = { "GET https://example.test/status" }
local THREE_REQUESTS = {
  "GET https://example.test/one",
  "###",
  "GET https://example.test/two",
  "###",
  "GET https://example.test/three",
}

-- Writes text to a real file. The curl stub uses it for the header, body and cookie files that curl would write.
local function write_real(path, text)
  local file = assert(io.open(path, "w"))
  file:write(text)
  file:close()
end

local function flag_values(cmd)
  local values, previous = {}, nil
  for _, arg in ipairs(cmd) do
    if previous then values[previous] = arg end
    previous = arg
  end
  return values
end

-- Replaces the curl process: it writes the reply of the URL to the files that the command names, sends the reply's
-- stderr, then reports the reply's exit status. Other processes, such as jq, run as they do.
local function stub_curl(replies)
  replace(vim, "system", function(cmd, opts, on_exit)
    if cmd[1] ~= "curl" then return real_system(cmd, opts, on_exit) end

    local reply = replies[cmd[#cmd]] or replies["*"] or {}
    local flags = flag_values(cmd)
    if flags["-D"] then write_real(flags["-D"], reply.headers or "") end
    if flags["-o"] then write_real(flags["-o"], reply.body or "") end
    if flags["--cookie-jar"] then write_real(flags["--cookie-jar"], reply.cookies or "") end
    if reply.stderr and opts and opts.stderr then opts.stderr(nil, reply.stderr) end

    local result =
      { code = reply.code or 0, signal = 0, stdout = reply.stats or '{ "response_code": 200 }', stderr = "" }
    if on_exit then on_exit(result) end
    return {
      wait = function()
        return result
      end,
      kill = function() end,
    }
  end)
end

-- Writes a file of the given name in a new temporary folder, and opens it, so its filetype is detected as on disk.
local function open_file(name, lines)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  dirs[#dirs + 1] = dir
  write_real(dir .. "/" .. name, table.concat(lines, "\n") .. "\n")
  vim.cmd.edit(dir .. "/" .. name)
  return vim.api.nvim_get_current_buf()
end

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function result_lines()
  local buf = UI.get_kulala_buffer()
  return buf and lines_of(buf) or {}
end

local function contains(lines, text)
  ---@param line string
  return vim.iter(lines):any(function(line)
    return line:find(text, 1, true) ~= nil
  end)
end

local function line_index(lines, text)
  for i, line in ipairs(lines) do
    if line:find(text, 1, true) then return i end
  end
end

local function floating_windows()
  return vim
    .iter(vim.api.nvim_list_wins())
    ---@param win integer
    :filter(function(win)
      return vim.api.nvim_win_get_config(win).relative ~= ""
    end)
    :totable()
end

local function close_floating_windows()
  for _, win in ipairs(floating_windows()) do
    pcall(vim.api.nvim_win_close, win, true)
  end
end

local function focus_result()
  vim.api.nvim_set_current_win(vim.fn.bufwinid(UI.get_kulala_buffer()))
end

-- Presses keys as the user does: the mapping of the buffer or of the global keymaps runs before the call returns.
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

-- Waits until the result window or a floating window shows the text, so a test reads the pane once it is drawn.
local function wait_for_text(text)
  vim.wait(3000, function()
    local shown = result_lines()
    for _, win in ipairs(floating_windows()) do
      vim.list_extend(shown, lines_of(vim.api.nvim_win_get_buf(win)))
    end
    return contains(shown, text)
  end, 10)
end

-- Runs the document, and returns once the expected number of responses has arrived and the result window is open.
local function run_and_wait(lines, responses)
  local buf = open_file("requests.http", lines)
  require("kulala").run_all()
  vim.wait(3000, function()
    local result = UI.get_kulala_buffer()
    return #DB.global_data.responses >= (responses or 1)
      and type(result) == "number"
      and contains(lines_of(result), "Request: ")
  end, 10)
  return buf
end

describe("editor result views (integration)", function()
  before_each(function()
    h.delete_all_maps()
    h.delete_all_bufs()
    -- Every test starts with a set-up plugin. Until setup runs, CONFIG.get() is the shared defaults table, so a test
    -- that writes to it first changes the defaults that every later setup copies.
    CONFIG.setup {}
    DB.global_data.responses = {}
    stub_curl { ["*"] = { headers = HEADERS, body = "hello", code = 0, stats = STATS } }
  end)

  after_each(function()
    vim.system = real_system
    vim.print = real_print
    vim.fn.confirm = real_confirm
    if vim.fn.getcwd() ~= saved_cwd then vim.cmd.lcd(saved_cwd) end
    close_floating_windows()
    h.delete_all_maps()
    h.delete_all_bufs()
    for _, dir in ipairs(dirs) do
      vim.fn.delete(dir, "rf")
    end
    dirs = {}
    DB.global_data.responses = {}
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The o key opens the result window on its default view
  it("opens the result window on the headers pane when o is pressed in an http buffer", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "", default_view = "headers" }
    local buf = run_and_wait(STATUS)
    UI.close_kulala_buffer()
    assert.is_nil(UI.get_kulala_window())

    vim.api.nvim_set_current_buf(buf)
    press("o")
    vim.wait(3000, function()
      return contains(result_lines(), "X-Kx: yes")
    end, 10)
    vim.wait(3000, function()
      return #DB.global_data.responses >= 2 and UI.get_kulala_buffer() ~= false
    end, 10)

    assert.is_true(contains(result_lines(), "X-Kx: yes"))
    assert.is_false(contains(result_lines(), "hello"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The i key shows the parsed request in a floating window
  it("shows POST, the URL and the Accept header in a floating window when i is pressed on the request", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    open_file("items.http", { "POST https://example.test/items", "Accept: application/json" })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    press("i")
    wait_for_text("POST https://example.test/items")

    local floats = floating_windows()
    assert.is_true(#floats >= 1)
    local shown = {}
    for _, win in ipairs(floats) do
      vim.list_extend(shown, lines_of(vim.api.nvim_win_get_buf(win)))
    end
    assert.is_true(contains(shown, "POST https://example.test/items"))
    assert.is_true(contains(shown, "Accept: application/json"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The S key shows the timing waterfall of the last response
  it("shows the connect and starttransfer timings and the total time when S is pressed", function()
    CONFIG.setup {}
    run_and_wait(STATUS)
    focus_result()

    press("S")
    wait_for_text("Total Time: 185ms")

    assert.is_true(contains(result_lines(), "connect"))
    assert.is_true(contains(result_lines(), "starttransfer"))
    assert.is_true(contains(result_lines(), "Total Time: 185ms"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Pane keys switch the result window to the matching pane
  local PANE_ROWS = {
    { key = "H", view = "headers", expect = { "X-Kx: yes" }, absent = { "hello" } },
    { key = "B", view = "body", expect = { "hello" }, absent = { "X-Kx: yes" } },
    { key = "A", view = "headers_body", expect = { "X-Kx: yes", "hello" } },
    { key = "V", view = "verbose", expect = { "* Connected to example.test", "hello" } },
    { key = "O", view = "script_output", expect = { "===== Pre Script Output", "===== Post Script Output" } },
    { key = "S", view = "stats", expect = { "connect", "Total Time" } },
    { key = "R", view = "report", expect = { "Summary" } },
  }

  for _, row in ipairs(PANE_ROWS) do
    -- @scenario specs/behaviours/editor-result-views.feature: Pane keys switch the result window to the matching pane
    it("shows the " .. row.view .. " pane when " .. row.key .. " is pressed in the result window", function()
      CONFIG.setup {}
      stub_curl {
        ["*"] = {
          headers = HEADERS,
          body = "hello",
          code = 0,
          stats = STATS,
          stderr = "* Connected to example.test port 443\n",
        },
      }
      run_and_wait(STATUS)
      focus_result()

      press(row.key)
      wait_for_text(row.expect[1])

      assert.are.equal(row.view, CONFIG.get().default_view)
      for _, text in ipairs(row.expect) do
        assert.is_true(contains(result_lines(), text), "missing " .. text)
      end
      for _, text in ipairs(row.absent or {}) do
        assert.is_false(contains(result_lines(), text), "unexpected " .. text)
      end
    end)
  end

  -- @scenario specs/behaviours/editor-result-views.feature: Script output pane shows the pre-request and post-request output
  it("shows the text printed before the request above the text printed after it in the script output pane", function()
    CONFIG.setup {}
    run_and_wait {
      "< {%",
      "-- lua",
      'client.log("PRE: before the request")',
      "%}",
      "GET https://example.test/status",
      "",
      "> {%",
      "-- lua",
      'client.log("POST: after the response")',
      "%}",
    }
    -- the response handler runs after the response is shown, so its output file is awaited
    vim.wait(3000, function()
      local file_path = require("kulala.globals").SCRIPT_POST_OUTPUT_FILE
      return vim.fn.filereadable(file_path) == 1
        and table.concat(vim.fn.readfile(file_path), "\n"):find("POST: after the response", 1, true) ~= nil
    end, 10)
    focus_result()

    press("O")
    wait_for_text("POST: after the response")

    local lines = result_lines()
    local before_at = line_index(lines, "PRE: before the request")
    local after_at = line_index(lines, "POST: after the response")
    assert.is_not_nil(before_at)
    assert.is_not_nil(after_at)
    assert.is_true(before_at < after_at)
  end)

  local JUMP_ROWS = {
    { key = "[", shown = "body one" },
    { key = "]", shown = "body three" },
  }

  for _, row in ipairs(JUMP_ROWS) do
    -- @scenario specs/behaviours/editor-result-views.feature: Bracket keys move to the previous or next stored response
    it("shows " .. row.shown .. " when " .. row.key .. " is pressed on response two", function()
      CONFIG.setup {}
      stub_curl {
        ["https://example.test/one"] = { headers = HEADERS, body = "body one", stats = STATS },
        ["https://example.test/two"] = { headers = HEADERS, body = "body two", stats = STATS },
        ["https://example.test/three"] = { headers = HEADERS, body = "body three", stats = STATS },
      }
      run_and_wait(THREE_REQUESTS, 3)
      focus_result()
      press("[")
      assert.is_true(contains(result_lines(), "body two"))

      press(row.key)
      wait_for_text(row.shown)

      assert.is_true(contains(result_lines(), row.shown))
      assert.is_false(contains(result_lines(), "body two"))
    end)
  end

  -- @scenario specs/behaviours/editor-result-views.feature: The ? key opens help that lists the result window keys
  it("opens a help window that lists the result window keys H and q", function()
    CONFIG.setup {}
    run_and_wait(STATUS)
    focus_result()

    press("?")
    wait_for_text("Close: `q`")

    local help = {}
    for _, win in ipairs(floating_windows()) do
      vim.list_extend(help, lines_of(vim.api.nvim_win_get_buf(win)))
    end
    assert.is_true(contains(help, "Show headers: `H`"))
    assert.is_true(contains(help, "Close: `q`"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The g? key shows the Kulala changelog in the result window
  it("shows the first line of the real NEWS.md in the result window when g? is pressed", function()
    CONFIG.setup {}
    run_and_wait(STATUS)
    focus_result()
    local news = FS.get_plugin_root_dir() .. "/../../NEWS.md"
    local first = vim.trim(vim.fn.readfile(news)[1])

    press("g?")
    wait_for_text(first)

    assert.is_true(contains(result_lines(), first))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The bar key switches the result window between split and float
  it("shows the result window as a float after the bar key is pressed on a split", function()
    CONFIG.setup { display_mode = "split" }
    run_and_wait(STATUS)
    focus_result()
    assert.are.equal("", vim.api.nvim_win_get_config(vim.fn.bufwinid(UI.get_kulala_buffer())).relative)

    press("|")
    vim.wait(3000, function()
      return #floating_windows() > 0
    end, 10)

    assert.are.equal("float", CONFIG.get().display_mode)
    assert.are_not.equal("", vim.api.nvim_win_get_config(vim.fn.bufwinid(UI.get_kulala_buffer())).relative)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Closing the result window with q leaves the http buffer open
  it("closes the result window with q and leaves the http buffer open", function()
    local buf = run_and_wait(THREE_REQUESTS)
    focus_result()
    assert.is_true(UI.get_kulala_buffer() and true or false)

    press("q")

    assert.is_false(UI.get_kulala_buffer() and true or false)
    assert.is_true(vim.api.nvim_buf_is_valid(buf))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The t key switches the last response between body and headers
  it("shows the headers of the last response when t is pressed in the http buffer", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    local buf = run_and_wait(STATUS)
    assert.is_true(contains(result_lines(), "hello"))

    vim.api.nvim_set_current_buf(buf)
    press("t")

    assert.is_true(contains(result_lines(), "X-Kx: yes"))
    assert.is_false(contains(result_lines(), "hello"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Enter on a result line jumps to its request in the buffer
  it("shows the body of the login response when Enter is pressed on its report line", function()
    stub_curl {
      ["https://example.test/login"] = { headers = HEADERS, body = "login body", code = 0, stats = STATS },
      ["*"] = { headers = HEADERS, body = "other body", code = 0, stats = STATS },
    }
    local lines = {}
    for i = 1, 10 do
      lines[i] = ""
    end
    vim.list_extend(lines, { "GET https://example.test/login", "", "###", "GET https://example.test/other" })
    run_and_wait(lines, 2)
    UI.show_report()
    local row = line_index(result_lines(), "https://example.test/login")
    assert.is_truthy(row)
    assert.is_truthy(result_lines()[row]:match("^%s*12"))

    focus_result()
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    press("<CR>")

    assert.is_true(contains(result_lines(), "login body"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The q key closes a floating result window
  it("closes the floating result window when q is pressed", function()
    CONFIG.setup { display_mode = "float" }
    run_and_wait(STATUS)
    focus_result()
    assert.is_not_nil(UI.get_kulala_window())

    press("q")
    vim.wait(3000, function()
      return UI.get_kulala_window() == nil
    end, 10)

    assert.is_nil(UI.get_kulala_window())
    assert.are.equal(0, #floating_windows() - #vim
      .iter(floating_windows())
      ---@param win integer
      :filter(function(win)
        return vim.api.nvim_win_get_buf(win) == UI.get_kulala_buffer()
      end)
      :totable())
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Enter on the JQ Filter line filters the body with that expression
  it(
    "shows only the first item with id 1 after the filter .[0] is entered on the JQ Filter line and Enter is pressed",
    function()
      CONFIG.setup {}
      stub_curl {
        ["*"] = { headers = "Content-Type: application/json\n\n", body = '[{"id": 1}, {"id": 2}]', stats = STATS },
      }
      run_and_wait { "GET https://example.test/items" }
      focus_result()

      press("F")
      -- the filter line is the fifth line of the result window; the test types the filter onto it
      vim.api.nvim_buf_set_lines(assert(UI.get_kulala_buffer()) --[[@as integer]], 4, 5, false, { "JQ Filter: .[0]" })
      vim.api.nvim_win_set_cursor(0, { 5, 0 })
      press("<CR>")
      wait_for_text('"id": 1')

      assert.is_true(contains(result_lines(), '"id": 1'))
      assert.is_false(contains(result_lines(), '"id": 2'))
    end
  )

  -- @scenario specs/behaviours/editor-result-views.feature: The All pane shows headers above the formatted body
  it("shows the headers above the formatted body when the All pane is shown", function()
    CONFIG.setup {}
    stub_curl { ["*"] = { headers = "Content-Type: application/json\n\n", body = '{"a":1}', stats = STATS } }
    run_and_wait(STATUS)
    focus_result()

    press("A")
    wait_for_text('"a": 1')

    local lines = result_lines()
    local header_at, body_at = line_index(lines, "Content-Type: application/json"), line_index(lines, '"a": 1')
    assert.is_not_nil(header_at)
    assert.is_not_nil(body_at)
    assert.is_true(header_at < body_at)
    assert.is_false(contains(lines, '{"a":1}'))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Verbose pane shows connection error lines above the verbose output
  it("shows the connection error above the verbose output when the verbose pane is shown", function()
    CONFIG.setup {}
    stub_curl {
      ["*"] = {
        headers = "",
        body = "",
        code = 7,
        stats = "",
        stderr = "curl: (7) Failed to connect to 127.0.0.1 port 9\n",
      },
    }
    run_and_wait(STATUS)
    focus_result()

    press("V")
    wait_for_text("curl: (7) Failed to connect")

    local lines = result_lines()
    local error_at = line_index(lines, "curl: (7) Failed to connect")
    local output_at = line_index(lines, "No response body (check Verbose output)")
    assert.is_not_nil(error_at)
    assert.is_not_nil(output_at)
    assert.is_true(error_at < output_at)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: A failed request shows its error in the result window
  it("shows the connection error in the result window after the failed request is run and V is pressed", function()
    CONFIG.setup {}
    stub_curl {
      ["*"] = {
        headers = "",
        body = "",
        code = 7,
        stats = "",
        stderr = "curl: (7) Failed to connect to 127.0.0.1 port 9\n",
      },
    }
    run_and_wait(STATUS)
    focus_result()
    assert.is_true(contains(result_lines(), "No response body (check Verbose output)"))

    press("V")
    wait_for_text("curl: (7) Failed to connect to 127.0.0.1 port 9")

    assert.is_true(contains(result_lines(), "curl: (7) Failed to connect to 127.0.0.1 port 9"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: A response that cannot be displayed shows an error and offers a bug report
  it("shows the Errors displaying response error and offers a bug report when the body cannot be formatted", function()
    CONFIG.setup {
      contenttypes = {
        ["application/json"] = {
          ft = "json",
          formatter = function()
            error("the formatter cannot read this body")
          end,
        },
      },
    }
    stub_curl { ["*"] = { headers = "Content-Type: application/json\n\n", body = '{"a":1}', stats = STATS } }
    local messages, prompts = {}, {}
    replace(vim, "print", function(...)
      for _, value in ipairs { ... } do
        table.insert(messages, tostring(value))
      end
    end)
    replace(vim.fn, "confirm", function(message)
      table.insert(prompts, message)
      return 2 -- No: the test records the offer and does not generate a report
    end)

    open_file("requests.http", STATUS)
    require("kulala").run_all()
    vim.wait(3000, function()
      return #DB.global_data.responses >= 1 and #prompts >= 1
    end, 10)

    assert.is_true(contains(messages, "Errors displaying response"))
    assert.is_true(contains(prompts, "This looks like a bug"))
  end)
end)
