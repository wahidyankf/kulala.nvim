-- Unit binding for editor-result-views.feature.
-- Hermetic: every boundary is a double for one test (see tests/unit/README.md). The result window, its keymaps and its
-- floats are real Neovim windows and buffers, which the allowed editor loop permits. Requests go through the curl double
-- of the behaviour doubles; the stderr of curl, the jq process and the output files of the scripts are doubled here.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local KEYMAPS = require("kulala.config.keymaps")
local Kulala = require("kulala")
local UI = require("kulala.ui")

local real_cmd = vim.cmd

local HEADERS = "HTTP/1.1 200 OK\nX-Kx: yes\nContent-Type: text/plain\n\n"
local STATS = '{ "response_code": 200, "timings": [ { "name": "connect", "duration": "0.035" }, '
  .. '{ "name": "starttransfer", "duration": "0.150" } ] }'

local JQ_OUTPUT = {} -- jq filter -> what the jq process prints for it
local restores = {} -- { owner, key, value } put back by restore_all()

-- Replaces one field for the test that follows; restore_all() puts every replaced field back.
local function swap(owner, key, value)
  table.insert(restores, { owner = owner, key = key, value = rawget(owner, key) })
  rawset(owner, key, value)
end

local function restore_all()
  for i = #restores, 1, -1 do
    rawset(restores[i].owner, restores[i].key, restores[i].value)
  end
  restores = {}
end

-- The curl double of the behaviour doubles also carries the stderr that curl writes, and answers the jq process.
local function install_processes()
  local curl = vim.system -- the curl double that D.install put in place
  swap(vim, "system", function(cmd, opts, on_exit)
    if cmd[1] == "jq" then
      local result = { code = 0, signal = 0, stdout = JQ_OUTPUT[cmd[2]] or "", stderr = "" }
      if on_exit then on_exit(result) end
      return {
        wait = function()
          return result
        end,
        kill = function() end,
      }
    end

    local reply = D.replies[cmd[#cmd]] or D.replies["*"] or {}
    if reply.stderr and opts and opts.stderr then opts.stderr(nil, reply.stderr) end
    return curl(cmd, opts, on_exit)
  end)
end

local function reply_with(extra)
  D.replies["*"] = vim.tbl_extend("force", { headers = HEADERS, body = "hello", code = 0, stats = STATS }, extra or {})
end

local function set_keymaps(opts)
  CONFIG.set(opts)
  KEYMAPS.setup_global_keymaps()
end

-- The global keymap names of the defaults and the names the tests add; only these keymaps are removed afterwards.
local KEYMAP_NAMES = vim.list_extend(vim.tbl_keys(KEYMAPS.default_global_keymaps), { "Second send key" })

local function drop_global_keymaps()
  for _, mode in ipairs { "n", "v" } do
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      if map.desc and vim.tbl_contains(KEYMAP_NAMES, map.desc) then pcall(vim.api.nvim_del_keymap, mode, map.lhs) end
    end
  end
end

-- Presses keys as the user does: the typed keys run before the call returns.
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

local function open_http(lines, ft)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. "." .. (ft or "http"))
  vim.api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = ft or "http"
  require("kulala.db").set_current_buffer(buf)
  return buf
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

local function lines_in(buf)
  return buf and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or {}
end

local function result_lines()
  return lines_in(UI.get_kulala_buffer())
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

local function focus_result()
  vim.api.nvim_set_current_win(vim.fn.bufwinid(UI.get_kulala_buffer()))
end

-- Runs the document with the result window, and returns once the expected number of responses has arrived.
local function run_and_wait(lines, responses)
  local buf = open_http(lines)
  Kulala.run_all()
  vim.wait(3000, function()
    return #DB.global_data.responses >= (responses or 1) and UI.get_kulala_buffer() ~= false
  end, 5)
  return buf
end

local THREE_REQUESTS = {
  "GET https://example.test/one",
  "###",
  "GET https://example.test/two",
  "###",
  "GET https://example.test/three",
}

local STATUS = { "GET https://example.test/status" }

describe("editor result views", function()
  before_each(function()
    D.install()
    install_processes()
    swap(vim.fn, "confirm", function()
      return 2 -- No: a bug report is never generated in a unit test
    end)
    swap(vim.fn, "strftime", function()
      return "2023-11-14 22:13:20" -- the response summary's time, fixed for the test
    end)
    close_floating_windows()
    CONFIG.set { debug = 3, default_view = "body", display_mode = "split" }
    CONFIG.get().initialized = true
    reply_with()
  end)

  after_each(function()
    drop_global_keymaps()
    restore_all()
    close_floating_windows()
    pcall(function()
      real_cmd("silent! only")
    end)
    local buf = UI.get_kulala_buffer()
    if buf then vim.api.nvim_buf_delete(buf, { force = true }) end
    D.reset()
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The o key opens the result window on its default view
  it("opens the result window on the headers pane when o is pressed and default_view is headers", function()
    CONFIG.set { default_view = "headers" }
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    local buf = run_and_wait(STATUS)
    UI.close_kulala_buffer()
    assert.is_nil(UI.get_kulala_window())

    vim.api.nvim_set_current_buf(buf)
    press("o")
    vim.wait(3000, function()
      return #DB.global_data.responses >= 2 and UI.get_kulala_buffer() ~= false
    end, 5)

    assert.is_true(contains(result_lines(), "X-Kx: yes"))
    assert.is_false(contains(result_lines(), "hello"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The i key shows the parsed request in a floating window
  it("shows POST, the URL and the Accept header in a floating window when i is pressed on the request", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    open_http { "POST https://example.test/items", "Accept: application/json" }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local before = #floating_windows()

    press("i")

    local floats = floating_windows()
    assert.is_true(#floats > before)
    local shown = lines_in(vim.api.nvim_win_get_buf(floats[#floats]))
    assert.is_true(contains(shown, "POST https://example.test/items"))
    assert.is_true(contains(shown, "Accept: application/json"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The S key shows the timing waterfall of the last response
  it("shows the connect and starttransfer timings and the total time when S is pressed", function()
    run_and_wait(STATUS)
    focus_result()

    press("S")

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
      reply_with { stderr = "* Connected to example.test port 443\n" }
      run_and_wait(STATUS)
      focus_result()

      press(row.key)

      assert.are.equal(row.view, CONFIG.get().default_view)
      for _, text in ipairs(row.expect) do
        assert.is_true(contains(result_lines(), text), "missing " .. text)
      end
      for _, text in ipairs(row.absent or {}) do
        assert.is_false(contains(result_lines(), text), "unexpected " .. text)
      end
    end)
  end

  local JUMP_ROWS = {
    { key = "[", shown = "body one" },
    { key = "]", shown = "body three" },
  }

  for _, row in ipairs(JUMP_ROWS) do
    -- @scenario specs/behaviours/editor-result-views.feature: Bracket keys move to the previous or next stored response
    it("shows " .. row.shown .. " when " .. row.key .. " is pressed on response two", function()
      D.replies["https://example.test/one"] = { headers = HEADERS, body = "body one", code = 0, stats = STATS }
      D.replies["https://example.test/two"] = { headers = HEADERS, body = "body two", code = 0, stats = STATS }
      D.replies["https://example.test/three"] = { headers = HEADERS, body = "body three", code = 0, stats = STATS }
      run_and_wait(THREE_REQUESTS, 3)
      focus_result()
      press("[")
      assert.is_true(contains(result_lines(), "body two"))

      press(row.key)

      assert.is_true(contains(result_lines(), row.shown))
      assert.is_false(contains(result_lines(), "body two"))
    end)
  end

  -- @scenario specs/behaviours/editor-result-views.feature: The ? key opens help that lists the result window keys
  it("opens a help window that lists the result window keys H and q", function()
    run_and_wait(STATUS)
    focus_result()

    press("?")

    local help = {}
    for _, win in ipairs(floating_windows()) do
      vim.list_extend(help, lines_in(vim.api.nvim_win_get_buf(win)))
    end
    assert.is_true(contains(help, "Show headers: `H`"))
    assert.is_true(contains(help, "Close: `q`"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The g? key shows the Kulala changelog in the result window
  it("shows the changelog text from NEWS.md in the result window when g? is pressed", function()
    local news = FS.get_plugin_root_dir() .. "/../../NEWS.md"
    D.files[news] = "# Changelog\n\n- Result window changelog entry\n"
    -- the changelog view changes into the docs directory; a unit test must not change the working directory
    swap(vim, "cmd", function(command)
      if command:find("^lcd ") then return end
      return real_cmd(command)
    end)
    run_and_wait(STATUS)
    focus_result()

    press("g?")

    assert.is_true(contains(result_lines(), "Result window changelog entry"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The bar key switches the result window between split and float
  it("shows the result window as a float after the bar key is pressed on a split", function()
    CONFIG.set { display_mode = "split" }
    run_and_wait(STATUS)
    focus_result()
    assert.are.equal("", vim.api.nvim_win_get_config(vim.fn.bufwinid(UI.get_kulala_buffer())).relative)

    press("|")

    assert.are.equal("float", CONFIG.get().display_mode)
    assert.are_not.equal("", vim.api.nvim_win_get_config(vim.fn.bufwinid(UI.get_kulala_buffer())).relative)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Closing the result window with q leaves the http buffer open
  it("closes the result window with q and leaves the http buffer open", function()
    local http = run_and_wait(STATUS)
    focus_result()
    assert.is_true(UI.get_kulala_buffer() and true or false)

    press("q")

    assert.is_false(UI.get_kulala_buffer() and true or false)
    assert.is_true(vim.api.nvim_buf_is_valid(http))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: The t key switches the last response between body and headers
  it("shows the headers of the last response when t is pressed in the http buffer", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    local http = run_and_wait(STATUS)
    assert.is_true(contains(result_lines(), "hello"))

    vim.api.nvim_set_current_buf(http)
    press("t")

    assert.is_true(contains(result_lines(), "X-Kx: yes"))
    assert.is_false(contains(result_lines(), "hello"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Enter on a result line jumps to its request in the buffer
  it("shows the body of the login response when Enter is pressed on its report line", function()
    D.replies["https://example.test/login"] = { headers = HEADERS, body = "login body", code = 0, stats = STATS }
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
    CONFIG.set { display_mode = "float" }
    run_and_wait(STATUS)
    focus_result()
    assert.is_not_nil(UI.get_kulala_window())

    press("q")

    assert.is_nil(UI.get_kulala_window())
    assert.is_false(UI.get_kulala_buffer() and true or false)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Enter on the JQ Filter line filters the body with that expression
  it(
    "shows only the first item with id 1 after the filter .[0] is entered on the JQ Filter line and Enter is pressed",
    function()
      CONFIG.options.contenttypes["application/json"].formatter = nil
      reply_with { headers = "Content-Type: application/json\n\n", body = '[{"id": 1}, {"id": 2}]' }
      JQ_OUTPUT[".[0]"] = '{\n  "id": 1\n}\n'
      run_and_wait { "GET https://example.test/items" }
      focus_result()

      press("F")
      -- the filter line is the fifth line of the result window; the test types the filter onto it
      vim.api.nvim_buf_set_lines(assert(UI.get_kulala_buffer()) --[[@as integer]], 4, 5, false, { "JQ Filter: .[0]" })
      vim.api.nvim_win_set_cursor(0, { 5, 0 })
      press("<CR>")

      assert.is_true(contains(result_lines(), '"id": 1'))
      assert.is_false(contains(result_lines(), '"id": 2'))
    end
  )

  -- @scenario specs/behaviours/editor-result-views.feature: The All pane shows headers above the formatted body
  it("shows the headers above the formatted body when the All pane is shown", function()
    CONFIG.options.contenttypes["application/json"].formatter = function()
      return '{\n  "a": 1\n}'
    end
    reply_with { headers = "Content-Type: application/json\n\n", body = '{"a":1}' }
    run_and_wait(STATUS)
    focus_result()

    press("A")

    local lines = result_lines()
    local header_at, body_at = line_index(lines, "Content-Type: application/json"), line_index(lines, '"a": 1')
    assert.is_not_nil(header_at)
    assert.is_not_nil(body_at)
    assert.is_true(header_at < body_at)
    assert.is_false(contains(lines, '{"a":1}'))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Verbose pane shows connection error lines above the verbose output
  it("shows the connection error above the verbose output when the verbose pane is shown", function()
    reply_with {
      headers = "",
      body = "",
      code = 7,
      stats = "",
      stderr = "curl: (7) Failed to connect to 127.0.0.1 port 9\n",
    }
    run_and_wait(STATUS)
    focus_result()

    press("V")

    local lines = result_lines()
    local error_at = line_index(lines, "curl: (7) Failed to connect")
    local output_at = line_index(lines, "No response body (check Verbose output)")
    assert.is_not_nil(error_at)
    assert.is_not_nil(output_at)
    assert.is_true(error_at < output_at)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: Script output pane shows the pre-request and post-request output
  it("shows the text printed before the request above the text printed after it in the script output pane", function()
    D.files[GLOBALS.SCRIPT_PRE_OUTPUT_FILE] = "PRE: before the request\n"
    D.files[GLOBALS.SCRIPT_POST_OUTPUT_FILE] = "POST: after the response\n"
    run_and_wait(STATUS)
    focus_result()

    press("O")

    local lines = result_lines()
    local before_at, after_at =
      line_index(lines, "PRE: before the request"), line_index(lines, "POST: after the response")
    assert.is_not_nil(before_at)
    assert.is_not_nil(after_at)
    assert.is_true(before_at < after_at)
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: A failed request shows its error in the result window
  it("shows the connection error in the result window after the failed request is run and V is pressed", function()
    reply_with {
      headers = "",
      body = "",
      code = 7,
      stats = "",
      stderr = "curl: (7) Failed to connect to 127.0.0.1 port 9\n",
    }
    run_and_wait(STATUS)
    focus_result()
    assert.is_true(contains(result_lines(), "No response body (check Verbose output)"))

    press("V")

    assert.is_true(contains(result_lines(), "curl: (7) Failed to connect to 127.0.0.1 port 9"))
  end)

  -- @scenario specs/behaviours/editor-result-views.feature: A response that cannot be displayed shows an error and offers a bug report
  it("shows the Errors displaying response error and offers a bug report when the body cannot be formatted", function()
    CONFIG.options.contenttypes["application/json"].formatter = function()
      error("the formatter cannot read this body")
    end
    reply_with { headers = "Content-Type: application/json\n\n", body = '{"a":1}' }
    local prompts = {}
    swap(vim.fn, "confirm", function(message)
      table.insert(prompts, message)
      return 2 -- No: the test records the offer and does not generate a report
    end)

    open_http(STATUS)
    Kulala.run_all()
    vim.wait(3000, function()
      return #DB.global_data.responses >= 1 and #prompts >= 1
    end, 5)

    assert.is_true(contains(D.messages, "Errors displaying response"))
    assert.is_true(contains(prompts, "This looks like a bug"))
  end)
end)
