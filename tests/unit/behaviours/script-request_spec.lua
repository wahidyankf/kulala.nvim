-- Unit binding for specs/behaviours/script-request.feature (SCRIPT-17 to SCRIPT-31).
-- The run uses the real command queue, parser and script engines. Every boundary is doubled: the Node process and curl
-- (vim.system), the files the plugin reads and writes, the notice sink, the clock, the environment and the build check.
-- The Node double plays each script as a stand-in: a Lua function that makes the same calls, on the same request and
-- variable files, as the TypeScript request object (engines/javascript/lib/src/lib/PreRequestRequest.ts and
-- PostRequest.ts). The real bundle is run by tests/functional/behaviours/script-request_spec.lua.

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
local Waits = require("unit.waits")
local percent_decode = require("kulala.utils.uri").decode
require("kulala.parser.string_variables_parser") -- loaded before any test: the hermetic helper refuses a module read during a test

local VARS = "/unit/scripts/requests/request_variables.json"
local GLOBAL_VARS = "/unit/scripts/global_variables.json"
local SCRIPT_TITLE = "Kulala JS Script Output"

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
  DB.global_data.replay = nil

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
  local lines = vim.iter(vim.split(text, "\n")):map(vim.trim):totable()
  return DOCUMENT.get_document(lines, "api.http")
end

local function script_notices()
  return vim.tbl_map(
    ---@param entry kulala.test.Notice
    function(entry)
      return entry.message
    end,
    vim
      .iter(world.logs)
      ---@param entry kulala.test.Notice
      :filter(function(entry)
        return entry.opts ~= nil and entry.opts.title == SCRIPT_TITLE
      end)
      :totable()
  )
end

local function script_output()
  local lines = {}
  for _, message in ipairs(script_notices()) do
    for _, line in ipairs(vim.split(vim.trim(message), "\n", { plain = true })) do
      table.insert(lines, line)
    end
  end
  return lines
end

local function sent_urls()
  return vim.tbl_map(
    ---@param sent kulala.test.CurlRun
    function(sent)
      return sent.url
    end,
    world.curl
  )
end

describe("Request object in pre-request and post-request scripts", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    install_doubles()
  end)

  after_each(function()
    snapshot:revert()
    restore_doubles()
  end)

  -- @scenario specs/behaviours/script-request.feature: request.skip cancels the request before it is sent
  it("sends no request and shows no response when a pre-request script calls request.skip", function()
    world.js["request.skip();"] = function(api)
      api.skip()
    end

    run(doc([[
      < {%
        request.skip();
      %}
      GET https://api.example.test/users
    ]]))

    assert.equal(0, #world.curl)
    assert.equal(0, #DB.global_data.responses)
    assert.same({}, REPORT.generate_requests_report())
  end)

  -- @scenario specs/behaviours/script-request.feature: request.replay sends the same request again
  it("sends the same request twice when the first post-request run calls request.replay", function()
    world.js["request.replay()"] = function(api)
      if api.iteration() == 1 then api.replay() end
    end

    run(doc([[
      GET https://api.example.test/users

      > {%
        if (request.iteration() === 1) { request.replay(); }
      %}
    ]]))

    assert.equal(2, #world.curl)
    assert.same({ "https://api.example.test/users", "https://api.example.test/users" }, sent_urls())
  end)

  -- @scenario specs/behaviours/script-request.feature: request.iteration gives the replay count starting at 1
  it("logs the iteration as 1 on the first run and 2 after the replay", function()
    world.js["client.log(request.iteration())"] = function(api)
      api.log(api.iteration())
      if api.iteration() == 1 then api.replay() end
    end

    run(doc([[
      GET https://api.example.test/users

      > {%
        client.log(request.iteration());
        if (request.iteration() === 1) { request.replay(); }
      %}
    ]]))

    assert.same({ "1", "2" }, script_output())
  end)

  -- @scenario specs/behaviours/script-request.feature: A request variable set by one request is not visible to the next request
  it("keeps the {{id}} of the next request unchanged after the previous request set id", function()
    world.js['request.variables.set("id"'] = function(api)
      api.variables.set("id", "7")
    end

    run(doc([[
      < {%
        request.variables.set("id", "7");
      %}
      GET https://api.example.test/items/1

      ###

      GET https://api.example.test/items/{{id}}
    ]]))

    assert.equal(2, #world.curl)
    assert.equal("https://api.example.test/items/{{id}}", percent_decode(world.curl[2].url))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.variables get and set accept dotted paths in JavaScript
  it("sets user.id to 5 with a dotted path and reads the same value back", function()
    world.js['request.variables.set("user.id"'] = function(api)
      api.variables.set("user.id", 5)
      api.log(api.variables.get("user.id"))
    end

    run(doc([[
      < {%
        request.variables.set("user.id", 5);
        client.log(request.variables.get("user.id"));
      %}
      GET https://api.example.test/users
    ]]))

    assert.same({ "5" }, script_output())
  end)

  -- @scenario specs/behaviours/script-request.feature: request.environment.get returns the variable value or null
  it("logs the environment value of base_url, then null for a name the environment lacks", function()
    world.files["/unit/project/http-client.env.json"] =
      vim.json.encode { dev = { base_url = "https://api.example.test" } }
    vim.g.kulala_selected_env = "dev"
    world.js['request.environment.get("base_url")'] = function(api)
      api.log(api.environment.get("base_url"))
      api.log(api.environment.get("missing"))
    end

    run(doc([[
      < {%
        client.log(request.environment.get("base_url"));
        client.log(request.environment.get("missing"));
      %}
      GET https://api.example.test/users
    ]]))

    assert.same({ "https://api.example.test", "null" }, script_output())
  end)

  -- @scenario specs/behaviours/script-request.feature: request.body.getRaw returns the body with its {{names}} left in place
  it("logs the body with {{userId}} left in place", function()
    world.js["client.log(request.body.getRaw())"] = function(api)
      api.log(api.body.getRaw())
    end

    run(doc([[
      < {%
        client.log(request.body.getRaw());
      %}
      POST https://api.example.test/users
      Content-Type: application/json

      {"id": "{{userId}}"}
    ]]))

    assert.same({ '{"id": "{{userId}}"}' }, script_output())
  end)

  -- @scenario specs/behaviours/script-request.feature: request.body.tryGetSubstituted fills in the variable values
  it("logs the body with 42 in place of {{userId}}", function()
    world.js["request.body.tryGetSubstituted()"] = function(api)
      api.log(api.body.tryGetSubstituted())
    end

    run(doc([[
      @userId = 42

      < {%
        client.log(request.body.tryGetSubstituted());
      %}
      POST https://api.example.test/users
      Content-Type: application/json

      {"id": "{{userId}}"}
    ]]))

    assert.same({ '{"id": "42"}' }, script_output())
  end)

  -- @scenario specs/behaviours/script-request.feature: request.body.getComputed returns the body exactly as curl sends it
  it("logs the computed body, which is the body the server receives", function()
    world.js["request.body.getComputed()"] = function(api)
      api.log(api.body.getComputed())
    end

    run(doc([[
      @userId = 42

      < {%
        client.log(request.body.getComputed());
      %}
      POST https://api.example.test/users
      Content-Type: application/json

      {"id": "{{userId}}"}
    ]]))

    local sent = world.curl[1]
    local body_path = flag_value(sent.cmd, "--data-binary")
    assert.is_truthy(body_path)
    assert.equal(world.files[body_path:sub(2)], script_output()[1])
    assert.equal('{"id": "42"}', world.files[body_path:sub(2)])
  end)

  -- @scenario specs/behaviours/script-request.feature: request.headers findByName and all return header names and values
  it("finds X-Id with value 9 by name and lists Accept with its value", function()
    world.js['request.headers.findByName("X-Id")'] = function(api)
      local found = api.headers.findByName("X-Id")
      api.log(found.name() .. " " .. found.tryGetSubstituted())
      for _, item in ipairs(api.headers.all()) do
        api.log(item.name() .. " " .. item.tryGetSubstituted())
      end
    end

    run(doc([[
      < {%
        const found = request.headers.findByName("X-Id");
        client.log(found.name() + " " + found.tryGetSubstituted());
        for (const item of request.headers.all()) {
          client.log(item.name() + " " + item.tryGetSubstituted());
        }
      %}
      GET https://api.example.test/users
      Accept: application/json
      X-Id: 9
    ]]))

    local lines = script_output()
    assert.is_true(vim.tbl_contains(lines, "X-Id 9"))
    assert.is_true(vim.tbl_contains(lines, "Accept application/json"))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.url shows the URL before and after its variables are filled in
  it("logs the raw URL with {{base}} and {{id}}, then the URL with both filled in", function()
    world.js["request.url.getRaw()"] = function(api)
      api.log(api.url.getRaw())
      api.log(api.url.tryGetSubstituted())
    end

    run(doc([[
      @base = https://api.example.test
      @id = 7

      < {%
        client.log(request.url.getRaw());
        client.log(request.url.tryGetSubstituted());
      %}
      GET {{base}}/users/{{id}}
    ]]))

    assert.same({ "{{base}}/users/{{id}}", "https://api.example.test/users/7" }, script_output())
  end)

  -- @scenario specs/behaviours/script-request.feature: request.method() returns the HTTP method of the request
  it("logs POST for request.method()", function()
    world.js["request.method()"] = function(api)
      api.log(api.method())
    end

    run(doc([[
      < {%
        client.log(request.method());
      %}
      POST https://api.example.test/users
    ]]))

    assert.same({ "POST" }, script_output())
  end)

  -- @scenario specs/behaviours/script-request.feature: Lua edits to the raw URL, body and headers change what is sent
  it("sends the edited URL, body and header that a Lua pre-request script wrote", function()
    run(doc([[
      < {%
        -- lua
        request.url_raw = "https://api.example.test/v2/users"
        request.body_raw = "{}"
        request.headers["X-Mode"] = "edited"
      %}
      POST https://api.example.test/v1/users
      X-Mode: original
      Content-Type: application/json

      {"id": 1}
    ]]))

    local sent = world.curl[1]
    assert.equal("https://api.example.test/v2/users", sent.url)
    assert.equal("{}", world.files[flag_value(sent.cmd, "--data-binary"):sub(2)])
    assert.is_truthy(vim.tbl_contains(sent.cmd, "X-Mode:edited"))
    assert.is_false(vim.tbl_contains(sent.cmd, "X-Mode:original"))
  end)

  -- @scenario specs/behaviours/script-request.feature: Lua edits to the raw URL, body and headers change what is sent
  it("sends the URL, body and header that a Lua pre-request script wrote to the _raw fields", function()
    run(doc([[
      < {%
        -- lua
        request.url_raw = "https://api.example.test/v2/users"
        request.body_raw = "{}"
        request.headers_raw["X-Mode"] = "edited"
      %}
      POST https://api.example.test/v1/users
      X-Mode: original
      Content-Type: application/json

      {"id": 1}
    ]]))

    local sent = world.curl[1]
    assert.equal("https://api.example.test/v2/users", sent.url)
    assert.equal("{}", world.files[flag_value(sent.cmd, "--data-binary"):sub(2)])
    assert.is_truthy(vim.tbl_contains(sent.cmd, "X-Mode:edited"))
    assert.is_false(vim.tbl_contains(sent.cmd, "X-Mode:original"))
  end)

  -- @scenario specs/behaviours/script-request.feature: A skip in a post-request script does not stop the request from being sent
  it("sends the request and shows its response when a post-request script calls request.skip", function()
    world.js["request.skip();"] = function(api)
      api.skip()
    end

    run(doc([[
      GET https://api.example.test/users

      > {%
        request.skip();
      %}
    ]]))

    assert.equal(1, #world.curl)
    assert.equal(1, #DB.global_data.responses)
    assert.is_true(vim.iter(REPORT.generate_requests_report()):any(function(line)
      return tostring(line[1] or line):find("https://api.example.test/users", 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/script-request.feature: A skipped request logs a warning that names the line where the request starts
  it("warns that the skipped request at its start line is skipped", function()
    world.js["request.skip();"] = function(api)
      api.skip()
    end

    run(doc([[
      GET https://api.example.test/first

      ###
      < {%
        request.skip();
      %}
      GET https://api.example.test/second
    ]]))

    ---@param entry kulala.test.Notice
    local warning = vim.iter(world.logs):find(function(entry)
      return entry.level == vim.log.levels.WARN
    end)
    assert.is_truthy(warning)
    assert.is_truthy(tostring(warning.message):find("is skipped", 1, true))
    assert.equal("4", tostring(warning.message):match("line: (%d+)"), tostring(warning.message))
  end)
end)
