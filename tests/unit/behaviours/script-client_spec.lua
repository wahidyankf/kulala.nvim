local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT = require("kulala.parser.document")
local ENV = require("kulala.parser.env")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local INLAY = require("kulala.inlay")
local JS = require("kulala.parser.scripts.engines.javascript")
local Logger = require("kulala.logger")
local ScriptUtils = require("kulala.parser.scripts.utils")
local UI = require("kulala.ui")
local Waits = require("unit.waits")
require("kulala.parser.string_variables_parser") -- loaded before any test: the hermetic helper refuses a module read during a test

-- The script folders and the global variables file are read once, before any test, because the hermetic helper refuses
-- file-system calls during a test. The client finds its files relative to the generated script, so the spec checks that.
local TMP_SCRIPTS_DIR = FS.get_tmp_scripts_dir()
local REQUEST_SCRIPTS_DIR = FS.get_request_scripts_dir()
local GLOBAL_VARS_FILE = FS.get_global_scripts_variables_file_path()
local NODE = "/unit/bin/node"

-- Every boundary of a request run is doubled: the Node process and the curl process (both through vim.system), the files
-- the plugin reads and writes, the global variables store, the buffer folder, the node_modules search and the log sink.
-- The node double stands for the TypeScript client; the real client is proven at integration (tests/functional/behaviours).
local world ---@type kulala.test.ScriptClientWorld

local function new_world()
  ---@class kulala.test.ScriptClientWorld
  ---@field node_reply fun(script: string, path?: string): table?
  local new = {
    json = {}, -- JSON the plugin reads and the client writes, by path
    files = {}, -- text the plugin writes, by path
    logs = {}, -- every log line with its level
    curl = {}, -- curl requests, in order
    node = {}, -- node runs, in order: { script = path }
    node_reply = function()
      return {}
    end, -- what the node double prints and writes for one script: { stdout, stderr, json }
    replies = {}, -- curl reply by URL, or "*" for any URL
    body = "",
    headers = "HTTP/1.1 200 OK\n",
    results = {}, -- the callback result of each request of a run
    uuid = 0,
  }
  return new
end

local function curl_job(cmd, opts, on_exit)
  local url = cmd[#cmd]
  local reply = world.replies[url] or world.replies["*"] or {}
  table.insert(world.curl, { url = url })
  world.body = reply.body or ""
  world.headers = reply.headers or world.headers

  local job = {
    code = reply.code or 0,
    signal = 0,
    stdout = reply.stats or '{"response_code": 200}',
  }
  if reply.errors and opts.stderr then opts.stderr(nil, reply.errors) end
  if on_exit then on_exit(job) end

  return {
    wait = function()
      return job
    end,
  }
end

local function node_job(cmd)
  local script = world.files[cmd[2]] or ""
  table.insert(world.node, { script = cmd[2] })

  local reply = world.node_reply(script, cmd[2]) or {}
  for path, value in pairs(reply.json or {}) do
    world.json[path] = value
  end

  local job = { code = reply.code or 0, signal = 0, stdout = reply.stdout or "", stderr = reply.stderr or "" }
  return {
    wait = function()
      return job
    end,
  }
end

local function fake_system(cmd, opts, on_exit)
  if cmd[1] == NODE then return node_job(cmd) end
  return curl_job(cmd, opts, on_exit)
end

local saved

local function install()
  world = new_world()
  saved = {
    executables = JS.executables,
    options = CONFIG.options,
    session = DB.session.js_build_ver_repo,
    settings = DB.settings.js_build_ver_local,
  }

  JS.executables = {
    node = { exists = true, path = NODE },
    pnpm = { exists = true, path = "/unit/bin/pnpm" },
  }
  CONFIG.set { debug = 3 }
  DB.session.js_build_ver_repo = "1.0.0"
  DB.settings.js_build_ver_local = "1.0.0"
  DB.global_data.responses = {}
  DB.global_data.replay = nil

  stub(Logger, "log", function(message, level)
    table.insert(world.logs, { message = tostring(message), level = level })
  end)
  stub(Logger, "debug", function() end)

  stub(FS, "write_file", function(path, content)
    world.files[path] = content
    return true
  end)
  stub(FS, "read_file", function(path)
    if world.files[path] ~= nil then return world.files[path] end
    if path == GLOBALS.BODY_FILE then return world.body end
    if path == GLOBALS.HEADERS_FILE then return world.headers end
    if path:match("/dist/[%w_]+%.js$") then return "// JavaScript support package\n" end
    return nil
  end)
  stub(FS, "file_exists", function(path)
    return path:match("/dist/[%w_]+%.js$") ~= nil
  end)
  stub(FS, "read_json", function(path)
    if path:match("package%.json$") then return { version = "1.0.0" } end
    if world.json[path] ~= nil then return vim.deepcopy(world.json[path]) end
    return nil
  end)
  stub(FS, "write_json", function(path, value)
    world.json[path] = vim.deepcopy(value)
    return true
  end)
  stub(FS, "delete_request_scripts_files", function() end)
  stub(FS, "delete_cached_files", function() end)
  stub(FS, "get_current_buffer_dir", "/unit/project")
  stub(FS, "get_uuid", function()
    world.uuid = world.uuid + 1
    return "uuid-" .. world.uuid
  end)
  stub(FS, "get_request_scripts_variables_file_path", "/unit/vars/request.json")
  stub(FS, "get_global_scripts_variables_file_path", GLOBAL_VARS_FILE)

  stub(vim.fs, "find", function()
    return {}
  end)
  stub(ENV, "get_env", {})
  stub(INLAY, "show", function() end)
  stub(INLAY, "clear", function() end)
  stub(UI, "open_default_view", function() end)
  stub(vim.fn, "executable", 1)
  stub(vim.fn, "localtime", 0)
  stub(vim.fn, "getfsize", function()
    return #world.body
  end)
  stub(vim, "system", fake_system)
  stub(vim.uv, "hrtime", function()
    return 0
  end) -- the request run times itself with the monotonic clock
end

local function restore()
  JS.executables = saved.executables
  CONFIG.options = saved.options
  DB.session.js_build_ver_repo = saved.session
  DB.settings.js_build_ver_local = saved.settings
  DB.global_data.responses = {}
  DB.global_data.replay = nil
  vim.g.kulala_js_installing = nil
end

-- Runs the requests as the editor runs a document, and waits until the expected number of requests has finished.
local function run(requests, expected)
  CMD.run_parser(requests, 0, function(success, _, line)
    table.insert(world.results, { success = success, line = line })
    return true
  end)
  Waits.until_true(function()
    return #world.results >= expected
  end, "the run did not finish its requests")
  Waits.drain()
  return world.results
end

local function doc(lines)
  return DOCUMENT.get_document(vim.tbl_map(vim.trim, lines), "api.http")
end

local function last_response()
  local responses = DB.global_data.responses
  return responses[#responses]
end

local function logged(fragment, level)
  ---@param entry kulala.test.Notice
  return vim.iter(world.logs):any(function(entry)
    return (level == nil or entry.level == level) and entry.message:find(fragment, 1, true) ~= nil
  end)
end

describe("Client script API for output, globals and flow control (unit)", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    install()
  end)

  after_each(function()
    snapshot:revert()
    restore()
  end)

  -- @scenario specs/behaviours/script-client.feature: client.log prints its text to Script Output and as a notice
  it("client.log prints its text to Script Output and as a notice", function()
    world.node_reply = function()
      return { stdout = "hello\n" }
    end

    run(
      doc {
        "GET https://api.example.com/log",
        "",
        "> {%",
        'client.log("hello");',
        "%}",
      },
      1
    )

    assert.equal("hello\n", last_response().script_post_output)
    assert.is_true(logged("hello", vim.log.levels.INFO))
  end)

  -- @scenario specs/behaviours/script-client.feature: Lua client.log prints inspected values, so a string is shown in quotes
  it("Lua client.log prints inspected values, so a string is shown in quotes", function()
    run(
      doc {
        "GET https://api.example.com/log",
        "",
        "> {%",
        "-- lua",
        'client.log("hello")',
        "client.log(42)",
        "%}",
      },
      1
    )

    assert.equal('"hello"\n42\n', last_response().script_post_output)
    assert.is_true(logged('"hello"', vim.log.levels.INFO))
  end)

  -- @scenario specs/behaviours/script-client.feature: client.global.set keeps a value for later requests
  it("client.global.set keeps a value for later requests", function()
    world.node_reply = function(script)
      if script:find('client.global.set("token", "abc")', 1, true) then
        return { json = { [GLOBAL_VARS_FILE] = { token = "abc" } } }
      end
      if script:find('client.global.get("token")', 1, true) then
        local globals = world.json[GLOBAL_VARS_FILE] or {}
        return { stdout = (globals.token or "") .. "\n" }
      end
      return {}
    end

    run(
      doc {
        "GET https://api.example.com/login",
        "",
        "> {%",
        'client.global.set("token", "abc");',
        "%}",
        "###",
        "GET https://api.example.com/next",
        "",
        "> {%",
        'client.log(client.global.get("token"));',
        "%}",
      },
      2
    )

    assert.equal("abc\n", last_response().script_post_output)
    assert.equal("abc", world.json[GLOBAL_VARS_FILE].token)
    -- The client reads and writes the globals file that the plugin reads, in the folder above the generated scripts.
    assert.equal(TMP_SCRIPTS_DIR .. "/global_variables.json", GLOBAL_VARS_FILE)
    local folder = REQUEST_SCRIPTS_DIR:gsub("//+", "/") .. "/" -- the cache folder may carry a doubled slash
    ---@param node_run kulala.test.NodeRun
    assert.is_true(vim.iter(world.node):all(function(node_run)
      return node_run.script:gsub("//+", "/"):find(folder, 1, true) == 1
    end))
  end)

  -- @scenario specs/behaviours/script-client.feature: client.global clear, clearAll and isEmpty manage globals in JavaScript
  it("client.global clear, clearAll and isEmpty manage globals in JavaScript", function()
    world.json[GLOBAL_VARS_FILE] = { a = "1", b = "2" }
    world.node_reply = function()
      return { stdout = "false\ntrue\n", json = { [GLOBAL_VARS_FILE] = {} } }
    end

    run(
      doc {
        "GET https://api.example.com/clear",
        "",
        "> {%",
        'client.global.clear("a");',
        "client.log(client.global.isEmpty());",
        "client.global.clearAll();",
        "client.log(client.global.isEmpty());",
        "%}",
      },
      1
    )

    assert.equal("false\ntrue\n", last_response().script_post_output)
    assert.same({}, world.json[GLOBAL_VARS_FILE])
  end)

  -- @scenario specs/behaviours/script-client.feature: Clearing globals removes exactly the globals the caller names
  it("Clearing globals removes exactly the globals the caller names", function()
    local cases = {
      { cleared = "a", arg = "a", left = { "b", "c" } },
      { cleared = "a and b", arg = { "a", "b" }, left = { "c" } },
      { cleared = "every global", arg = nil, left = {} },
    }

    for _, case in ipairs(cases) do
      world.json[GLOBAL_VARS_FILE] = { a = "1", b = "2", c = "3" }
      ScriptUtils.clear_global(case.arg)

      local still_set = vim.tbl_keys(world.json[GLOBAL_VARS_FILE] or {})
      table.sort(still_set)
      assert.same(case.left, still_set, "caller clears " .. case.cleared)
    end
  end)

  -- @scenario specs/behaviours/script-client.feature: client.exit ends the rest of a JavaScript script at once
  it("client.exit ends the rest of a JavaScript script at once", function()
    -- The node double models the process ending at client.exit(): only the output before it reaches the plugin.
    world.node_reply = function()
      return { stdout = "before\n" }
    end

    run(
      doc {
        "GET https://api.example.com/exit",
        "",
        "> {%",
        'client.log("before");',
        "client.exit();",
        'client.log("after");',
        "%}",
      },
      1
    )

    local output = last_response().script_post_output
    assert.is_true(output:find("before", 1, true) ~= nil)
    assert.is_nil(output:find("after", 1, true))
  end)

  -- @scenario specs/behaviours/script-client.feature: client.responses by name gives the newest response saved under that name
  it("client.responses by name gives the newest response saved under that name", function()
    world.replies["https://api.example.com/login/1"] = { stats = '{"response_code": 200}' }
    world.replies["https://api.example.com/login/2"] = { stats = '{"response_code": 201}' }

    run(
      doc {
        "# @name login",
        "GET https://api.example.com/login/1",
        "###",
        "# @name login",
        "GET https://api.example.com/login/2",
        "###",
        "GET https://api.example.com/read",
        "",
        "> {%",
        "-- lua",
        'client.log(client.responses["login"].response_code)',
        "%}",
      },
      3
    )

    assert.equal("201\n", last_response().script_post_output)
  end)

  -- @scenario specs/behaviours/script-client.feature: A Lua script reading a response name that was never sent gets nil
  it("A Lua script reading a response name that was never sent gets nil", function()
    run(
      doc {
        "GET https://api.example.com/read",
        "",
        "> {%",
        "-- lua",
        'client.log(client.responses["missing"])',
        "%}",
      },
      1
    )

    assert.equal("nil\n", last_response().script_post_output)
  end)
end)
