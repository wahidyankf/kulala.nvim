-- Unit binding for specs/behaviours/script-report.feature (SCRIPT-56 to SCRIPT-67, except SCRIPT-64).
-- The run uses the real command queue, parser, script engines and report module. Every boundary is doubled: the Node
-- process and curl (vim.system), the files the plugin reads and writes, the notice sink, the clock, the environment and
-- the build check. The Node double plays each JavaScript script as a stand-in that calls the same client functions as
-- the bundle (client.log), and Lua scripts run in the real Lua engine. The integration level is
-- tests/functional/behaviours/script-report_spec.lua.

local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT = require("kulala.parser.document")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local INLAY = require("kulala.inlay")
local JS = require("kulala.parser.scripts.engines.javascript")
local Logger = require("kulala.logger")
local REPORT = require("kulala.ui.report")
local UI = require("kulala.ui")
local Waits = require("unit.waits")
require("kulala.parser.string_variables_parser") -- loaded before any test: the hermetic helper refuses a module read during a test

local VARS = "/unit/scripts/requests/request_variables.json"
local GLOBAL_VARS = "/unit/scripts/global_variables.json"

local world

local function new_world()
  return {
    files = {}, -- path -> text: the whole in-memory file system
    curl = {}, -- every curl send, in order: { url = ..., cmd = ... }
    node_runs = 0,
    js = {}, -- text found in a JS script -> the stand-in that plays it
    replies = {}, -- url (or "*") -> { stats, headers, body } that the curl double writes back
    logs = {}, -- every notice the plugin prints: { message, level, opts }
    results = {}, -- the callback result of each request
    uuid = 0,
  }
end

local function json_at(path)
  local text = world.files[path]
  return text and vim.json.decode(text) or {}
end

local function get_path(tbl, key)
  local value = tbl
  for part in key:gmatch("[^%.]+") do
    if type(value) ~= "table" then return nil end
    value = value[part]
  end
  return value
end

local function set_path(tbl, key, value)
  local parts = vim.split(key, ".", { plain = true })
  local node = tbl
  for i = 1, #parts - 1 do
    node[parts[i]] = node[parts[i]] or {}
    node = node[parts[i]]
  end
  node[parts[#parts]] = value
end

-- The request object of a script: the same calls, on the same files, as the TypeScript request object.
local function make_api(out)
  local api = {}
  local function vars()
    return json_at(VARS)
  end
  local function save(tbl)
    world.files[VARS] = vim.json.encode(tbl)
  end
  local function req()
    return json_at(GLOBALS.REQUEST_FILE)
  end
  local function text(value)
    if value == nil then return "null" end
    if type(value) == "table" then return vim.json.encode(value) end
    return tostring(value)
  end

  api.log = function(value)
    table.insert(out, text(value))
  end
  api.skip = function()
    local tbl = vars()
    tbl.__skip_request = "true"
    save(tbl)
  end
  api.replay = function()
    local tbl = vars()
    tbl.__replay_request = "true"
    save(tbl)
  end
  api.iteration = function()
    return vars().__iteration
  end
  api.variables = {
    get = function(key)
      return get_path(vars(), key)
    end,
    set = function(key, value)
      local tbl = vars()
      set_path(tbl, key, value)
      save(tbl)
    end,
  }
  api.environment = {
    get = function(key)
      return get_path(req().environment or {}, key)
    end,
  }
  api.body = {
    getRaw = function()
      return req().body_raw
    end,
    tryGetSubstituted = function()
      return req().body
    end,
    getComputed = function()
      return req().body_computed
    end,
  }
  api.headers = {
    findByName = function(name)
      local value = (req().headers or {})[name]
      if value == nil then return nil end
      return {
        name = function()
          return name
        end,
        tryGetSubstituted = function()
          return value
        end,
      }
    end,
    all = function()
      local items = {}
      for name, value in pairs(req().headers or {}) do
        table.insert(items, {
          name = function()
            return name
          end,
          tryGetSubstituted = function()
            return value
          end,
        })
      end
      return items
    end,
  }
  api.url = {
    getRaw = function()
      return req().url_raw
    end,
    tryGetSubstituted = function()
      return req().url
    end,
  }
  api.method = function()
    return req().method
  end
  return api
end

local function node_job(cmd)
  world.node_runs = world.node_runs + 1
  local script = world.files[cmd[2]] or ""
  local out, stderr = {}, ""

  for marker, play in pairs(world.js) do
    if script:find(marker, 1, true) then
      local ok, err = pcall(play, make_api(out))
      if not ok then stderr = tostring(err) end
    end
  end

  local job = { code = 0, signal = 0, stdout = #out > 0 and (table.concat(out, "\n") .. "\n") or "", stderr = stderr }
  return {
    wait = function()
      return job
    end,
  }
end

local function flag_value(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function curl_job(cmd, _, on_exit)
  local url = cmd[#cmd]
  local reply = world.replies[url] or world.replies["*"] or {}
  table.insert(world.curl, { url = url, cmd = cmd })

  local headers_path, body_path = flag_value(cmd, "-D"), flag_value(cmd, "-o")
  if headers_path then world.files[headers_path] = reply.headers or "HTTP/1.1 200 OK\n" end
  if body_path then world.files[body_path] = reply.body or "{}" end

  local job = { code = 0, signal = 0, stdout = reply.stats or '{"response_code": 200}', stderr = "" }
  if on_exit then on_exit(job) end

  return {
    wait = function()
      return job
    end,
  }
end

local function fake_system(cmd, opts, on_exit)
  if cmd[1] == JS.executables.node.path then return node_job(cmd) end
  return curl_job(cmd, opts, on_exit)
end

local CACHED_FILES = {
  GLOBALS.REQUEST_FILE,
  GLOBALS.BODY_FILE,
  GLOBALS.HEADERS_FILE,
  GLOBALS.ASSERT_OUTPUT_FILE,
  GLOBALS.SCRIPT_PRE_OUTPUT_FILE,
  GLOBALS.SCRIPT_POST_OUTPUT_FILE,
}

local saved
local temp_no = 0

local function temp_file()
  temp_no = temp_no + 1
  return "/unit/tmp/body-" .. temp_no
end

local function install_doubles()
  world = new_world()
  saved = { js = JS.executables, options = CONFIG.options, responses = DB.global_data.responses }

  JS.executables = {
    node = { exists = true, path = "/unit/bin/node" },
    pnpm = { exists = true, path = "/unit/bin/pnpm" },
  }
  CONFIG.options = vim.tbl_deep_extend("force", vim.deepcopy(CONFIG.defaults), { debug = true })
  DB.global_data.responses = {}
  DB.global_data.current_response_pos = nil
  DB.global_data.replay = nil
  CMD.queue:reset()

  stub(JS, "install_dependencies", true)
  stub(Logger, "log", function(message, level, opts)
    table.insert(world.logs, { message = message, level = level, opts = opts })
  end)
  stub(Logger, "debug", function() end)
  -- The parser takes its line offset from the cursor in a non-HTTP buffer, which earlier specs leave behind.
  stub(FS, "is_non_http_file", false)

  stub(FS, "write_file", function(path, content, append)
    world.files[path] = append and ((world.files[path] or "") .. content) or content
    return true
  end)
  stub(FS, "read_file", function(path)
    if world.files[path] ~= nil then return world.files[path] end
    if path:match("/dist/[%w_]+%.js$") then return "// JavaScript support package\n" end
    return nil
  end)
  stub(FS, "file_exists", function(path)
    return world.files[path] ~= nil or path:match("/dist/[%w_]+%.js$") ~= nil
  end)
  stub(FS, "read_json", function(path)
    if not world.files[path] then return nil end
    return vim.json.decode(world.files[path])
  end)
  stub(FS, "write_json", function(path, value)
    world.files[path] = vim.json.encode(value)
    return true
  end)
  stub(FS, "delete_request_scripts_files", function()
    world.files[VARS] = nil
  end)
  stub(FS, "delete_cached_files", function()
    for _, path in ipairs(CACHED_FILES) do
      world.files[path] = nil
    end
  end)
  stub(FS, "get_current_buffer_dir", "/unit/project")
  stub(FS, "get_binary_temp_file", temp_file)
  stub(FS, "open_handle", function(path)
    world.files[path] = world.files[path] or ""
    local handle = {}
    function handle.write(self, text)
      world.files[path] = world.files[path] .. text
      return self
    end
    function handle.close()
      return true
    end
    return handle
  end)
  stub(FS, "get_temp_file", temp_file)
  stub(FS, "get_uuid", function()
    world.uuid = world.uuid + 1
    return "uuid-" .. world.uuid
  end)
  stub(FS, "get_request_scripts_variables_file_path", VARS)
  stub(FS, "get_global_scripts_variables_file_path", GLOBAL_VARS)

  stub(vim.fs, "find", function()
    return {}
  end)
  stub(vim.fn, "environ", {})
  stub(FS, "find_file_in_parent_dirs", function(name)
    if type(name) == "string" and world.files["/unit/project/" .. name] then return "/unit/project/" .. name end
  end)
  stub(FS, "find_files_in_parent_dirs", function(name)
    local path = "/unit/project/" .. name
    return world.files[path] and { path } or {}
  end)
  stub(INLAY, "show", function() end)
  stub(INLAY, "clear", function() end)
  stub(vim.fn, "executable", 1)
  stub(vim.fn, "localtime", 0)
  stub(vim.fn, "strftime", "Jan 01 00:00:00")
  stub(vim.fn, "getfsize", function(path)
    return world.files[path] and #world.files[path] or -1
  end)
  stub(vim, "system", fake_system)
  stub(vim.uv, "hrtime", function()
    return 0
  end)
end

local function restore_doubles()
  JS.executables = saved.js
  CONFIG.options = saved.options
  DB.global_data.responses = {}
  DB.global_data.replay = nil
  vim.g.kulala_js_installing = nil
end

-- Runs the requests as the editor runs a document, then waits until the queue has finished every request.
local function run(requests)
  CMD.run_parser(requests, 0, function(success, _, line)
    table.insert(world.results, { success = success, line = line })
    return true
  end)
  Waits.until_true(function()
    return CMD.queue.done >= CMD.queue.total
  end, "the run did not finish its queue")
  Waits.drain()
  return world.results
end

local function doc(text)
  if type(text) == "table" then text = table.concat(text, "\n") end
  local lines = vim.iter(vim.split(text, "\n")):map(vim.trim):totable()
  return DOCUMENT.get_document(lines, "api.http")
end

local function reset_run()
  DB.global_data.responses = {}
  DB.global_data.current_response_pos = nil
  world.curl = {}
  world.logs = {}
  world.results = {}
end

local function report_lines()
  return (REPORT.generate_requests_report())
end

local function has_line(lines, predicate)
  return vim.iter(lines):any(predicate)
end

local function line_index(lines, predicate)
  for i, line in ipairs(lines) do
    if predicate(line) then return i end
  end
end

local function notice_has(text)
  ---@param entry kulala.test.Notice
  return vim.iter(world.logs):any(function(entry)
    return tostring(entry.message):find(text, 1, true) ~= nil
  end)
end

-- Runs the document through the same entry point as the editor's run-all command, UI.open_all.
local function run_buffer(lines, buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_current_buf(buf)
  UI.open_all(nil, 0)
  Waits.until_true(function()
    return CMD.queue.done >= CMD.queue.total
  end, "the run did not finish its queue")
  Waits.drain()
end

-- A buffer named as an HTTP file, so the parser reads the whole buffer and not only the current line.
local function http_buf()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, "/unit/project/api-" .. buf .. ".http")
  return buf
end

local function bool_setting(text)
  if text == "true" then return true end
  if text == "false" then return false end
  return text
end

describe("Script output and summary in the run report", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    install_doubles()
    CONFIG.options.initialized = true
    CONFIG.options.default_view = function() end
  end)

  after_each(function()
    snapshot:revert()
    restore_doubles()
  end)

  -- @scenario specs/behaviours/script-report.feature: Pre- and post-request script output sit under --> and <-- markers
  it("shows the pre-request output under a --> marker and the post-request output under a <-- marker", function()
    world.js['client.log("before");'] = function(api)
      api.log("before")
    end
    world.js['client.log("after");'] = function(api)
      api.log("after")
    end

    run(doc([[
      < {%
        client.log("before");
      %}
      GET https://api.example.test/users

      > {%
        client.log("after");
      %}
    ]]))

    local lines = report_lines()
    local pre_marker = line_index(lines, function(line)
      return line:find("--> Pre-script:", 1, true) ~= nil
    end)
    local before = line_index(lines, function(line)
      return vim.trim(line) == "before"
    end)
    local post_marker = line_index(lines, function(line)
      return line:find("<-- Post-script:", 1, true) ~= nil
    end)
    local after = line_index(lines, function(line)
      return vim.trim(line) == "after"
    end)

    assert.is_truthy(pre_marker and before and post_marker and after, vim.inspect(lines))
    assert.is_true(pre_marker < before)
    assert.is_true(before < post_marker)
    assert.is_true(post_marker < after)
  end)

  -- @scenario specs/behaviours/script-report.feature: ui.report.show_script_output decides when script output is shown
  it("shows the script output exactly when the setting and the request outcome call for it", function()
    local rows = {
      { setting = "true", code = 200, shown = true },
      { setting = "false", code = 200, shown = false },
      { setting = "on_error", code = 200, shown = false },
      { setting = "on_error", code = 500, shown = true },
    }
    world.js['client.log("hello");'] = function(api)
      api.log("hello")
    end

    for _, row in ipairs(rows) do
      reset_run()
      CONFIG.options.ui.report.show_script_output = bool_setting(row.setting)
      world.replies["*"] = { stats = ('{"response_code": %d}'):format(row.code) }

      run(doc([[
        < {%
          client.log("hello");
        %}
        GET https://api.example.test/users
      ]]))

      local shown = has_line(report_lines(), function(line)
        return vim.trim(line) == "hello"
      end)
      assert.equal(row.shown, shown, vim.inspect(row))
    end
  end)

  -- @scenario specs/behaviours/script-report.feature: ui.disable_script_print_output hides the notices printed by scripts
  it("prints no notice with the text hi when disable_script_print_output is true", function()
    world.js['client.log("hi");'] = function(api)
      api.log("hi")
    end
    local lines = {
      "< {%",
      '  client.log("hi");',
      "%}",
      "GET https://api.example.test/users",
    }

    -- CONFIG.setup mirrors each ui option to the top level, and the JavaScript engine reads the top-level copy
    CONFIG.options.ui.disable_script_print_output = true
    CONFIG.options.disable_script_print_output = true
    run(doc(lines))
    assert.is_false(notice_has("hi"))

    -- control: the same script prints its notice when the setting is off
    reset_run()
    CONFIG.options.ui.disable_script_print_output = false
    CONFIG.options.disable_script_print_output = false
    run(doc(lines))
    assert.is_true(notice_has("hi"))
  end)

  -- @scenario specs/behaviours/script-report.feature: Several JavaScript scripts in one phase show the output of each one, in order
  it("shows the output of both pre-request scripts, the first before the second", function()
    world.files["/unit/project/one.js"] = 'client.log("one");'
    world.files["/unit/project/two.js"] = 'client.log("two");'
    world.js['client.log("one");'] = function(api)
      api.log("one")
    end
    world.js['client.log("two");'] = function(api)
      api.log("two")
    end

    run(doc([[
      < /unit/project/one.js
      < /unit/project/two.js
      GET https://api.example.test/users
    ]]))

    local lines = report_lines()
    local first, second
    for i, line in ipairs(lines) do
      if vim.trim(line) == "one" then first = first or i end
      if vim.trim(line) == "two" then second = second or i end
    end
    assert.is_truthy(first and second, vim.inspect(lines))
    assert.is_true(first < second)
  end)

  -- @scenario specs/behaviours/script-report.feature: The report lists the responses of the latest run only
  it("lists one response after a later run of one request", function()
    local buf = http_buf()

    run_buffer({
      "GET https://api.example.test/one",
      "###",
      "GET https://api.example.test/two",
      "###",
      "GET https://api.example.test/three",
    }, buf)
    assert.equal(3, #DB.global_data.responses)

    run_buffer({ "GET https://api.example.test/latest" }, buf)

    local rows = vim
      .iter(report_lines())
      ---@param line string
      :filter(function(line)
        return line:find("https://api.example.test/", 1, true) ~= nil
      end)
      :totable()
    assert.equal(1, #rows)
    assert.is_truthy(rows[1]:find("https://api.example.test/latest", 1, true))
  end)

  -- @scenario specs/behaviours/script-report.feature: The report summary counts requests and asserts, in total and failed
  it("counts 3 requests in total and 1 failed, and 4 asserts in total and 1 failed", function()
    world.replies["https://api.example.test/fail"] = { stats = '{"response_code": 500}' }

    run(doc([[
      GET https://api.example.test/ok-1

      > {%
        -- lua
        assert.is_true(true, "first check")
        assert.is_true(true, "second check")
      %}

      ###

      GET https://api.example.test/ok-2

      > {%
        -- lua
        assert.is_true(true, "third check")
      %}

      ###

      GET https://api.example.test/fail

      > {%
        -- lua
        assert.is_true(false, "fourth check")
      %}
    ]]))

    local function numbers_on(label)
      ---@param line string
      local row = vim.iter(report_lines()):find(function(line)
        return line:find(label, 1, true) ~= nil
      end)
      local numbers = {}
      for n in row:gmatch("%d+") do
        table.insert(numbers, tonumber(n))
      end
      return numbers
    end

    assert.same({ 3, 2, 1 }, numbers_on("Requests"))
    assert.same({ 4, 3, 1 }, numbers_on("Asserts"))
  end)

  -- @scenario specs/behaviours/script-report.feature: ui.report.show_summary set to false hides the Summary table
  it("has no Summary table when ui.report.show_summary is false", function()
    local lines = {
      "GET https://api.example.test/users",
    }

    CONFIG.options.ui.report.show_summary = false
    run(doc(lines))
    assert.is_false(has_line(report_lines(), function(line)
      return line:find("Summary", 1, true) ~= nil
    end))

    reset_run()
    CONFIG.options.ui.report.show_summary = true
    run(doc(lines))
    assert.is_true(has_line(report_lines(), function(line)
      return line:find("Summary", 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/script-report.feature: The summary line shows Env, Status and Assert as success, failed or a dash
  it("shows the environment, the HTTP status code and the assert result on the summary line", function()
    vim.g.kulala_selected_env = "dev"
    local cases = {
      { response = 200, assert = nil, status = "200", shown = "-" },
      { response = 500, assert = nil, status = "500", shown = "-" },
      { response = 200, assert = true, status = "200", shown = "success" },
      { response = 200, assert = false, status = "200", shown = "failed" },
    }

    for _, case in ipairs(cases) do
      reset_run()
      world.replies["https://api.example.test/status"] = { stats = ('{"response_code": %d}'):format(case.response) }
      local assert_line = case.assert == nil and "" or ('assert.is_true(%s, "check")'):format(tostring(case.assert))

      run(doc { "GET https://api.example.test/status", "", "> {%", "  -- lua", "  " .. assert_line, "%}" })

      local scratch = vim.api.nvim_create_buf(false, true)
      REPORT.set_response_summary(scratch)
      ---@param line string
      local summary = vim.iter(vim.api.nvim_buf_get_lines(scratch, 0, -1, false)):find(function(line)
        return line:find("Env: dev", 1, true) ~= nil
      end)

      assert.is_truthy(summary)
      assert.is_truthy(summary:find("Status: " .. case.status, 1, true))
      assert.is_truthy(summary:find("Assert: " .. case.shown, 1, true))
    end

    vim.g.kulala_selected_env = nil
  end)

  -- @scenario specs/behaviours/script-report.feature: A top-level show_request_summary setting hides the request summary
  it("hides the request summary when the top-level show_request_summary is false", function()
    run_buffer({ "GET https://api.example.test/users" }, http_buf())

    local function summary_shown()
      local scratch = vim.api.nvim_create_buf(false, true)
      REPORT.set_response_summary(scratch)
      return has_line(vim.api.nvim_buf_get_lines(scratch, 0, -1, false), function(line)
        return line:find("Request:", 1, true) ~= nil
      end)
    end

    CONFIG.options.show_request_summary = false
    CONFIG.options.ui.show_request_summary = true
    assert.is_false(summary_shown())

    -- control: without the top-level setting the default summary is shown
    CONFIG.options.show_request_summary = nil
    assert.is_true(summary_shown())
  end)

  -- @scenario specs/behaviours/script-report.feature: ui.report.show_asserts_output decides when assert output is shown
  it("shows the assert output exactly when the setting and the assert result call for it", function()
    local rows = {
      { setting = "true", result = "passes", shown = true },
      { setting = "false", result = "fails", shown = false },
      { setting = "on_error", result = "passes", shown = false },
      { setting = "on_error", result = "fails", shown = true },
      { setting = "failed_only", result = "passes", shown = false },
      { setting = "failed_only", result = "fails", shown = true },
    }

    for _, row in ipairs(rows) do
      reset_run()
      CONFIG.options.ui.report.show_asserts_output = bool_setting(row.setting)
      local assertion = row.result == "passes" and 'assert.is_true(true, "check ok")'
        or 'assert.is_true(false, "check failed")'
      local message = row.result == "passes" and "check ok" or "check failed"

      run(doc(([[
        GET https://api.example.test/users

        > {%%
          -- lua
          %s
        %%}
      ]]):format(assertion)))

      local shown = has_line(report_lines(), function(line)
        return line:find(message, 1, true) ~= nil
      end)
      assert.equal(row.shown, shown, vim.inspect(row))
    end
  end)

  -- @scenario specs/behaviours/script-report.feature: show_asserts_output on_error follows the request status, not the assert status
  it("shows the assert output for a 500 response whose asserts all pass", function()
    world.replies["*"] = { stats = '{"response_code": 500}' }
    CONFIG.options.ui.report.show_asserts_output = "on_error"

    run(doc([[
      GET https://api.example.test/users

      > {%
        -- lua
        assert.is_true(true, "check ok")
      %}
    ]]))

    assert.is_true(has_line(report_lines(), function(line)
      return line:find("check ok", 1, true) ~= nil
    end))
  end)
end)
