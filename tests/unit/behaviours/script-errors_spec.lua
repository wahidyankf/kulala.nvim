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
local Waits = require("unit.waits")
-- Loaded before any test: the hermetic helper refuses a module read during a test.
require("kulala.parser.string_variables_parser")

-- Every boundary of a request run is doubled: the Node process and the curl process (both through vim.system), the
-- files the plugin reads and writes, the buffer directory, the node_modules folders and the log sink. Nothing reaches
-- the machine.
local world ---@type kulala.test.ScriptErrorsWorld

local function ancestors(path)
  local out, current = {}, path
  while current and current ~= "" do
    table.insert(out, current)
    local parent = current:match("^(.*)/[^/]*$")
    if not parent or parent == current then break end
    current = parent
  end
  return out
end

local function new_world()
  ---@class kulala.test.ScriptErrorsWorld
  ---@field node_reply fun(script: string, path?: string): table?
  local new = {
    files = {}, -- what the plugin wrote, by path
    sources = {}, -- script files the plugin reads, by path
    exists = {}, -- other paths that exist
    events = {}, -- ordered steps: log lines, requests, node processes
    logs = {}, -- every log line with its level
    curl = {}, -- curl requests, in the order they were sent
    node_runs = {}, -- node processes, in order
    replies = {}, -- curl reply by URL, "*" for any URL
    node_reply = function()
      return {}
    end,
    packages = {}, -- node_modules folder -> package name -> text the package prints
    dirs = {}, -- node_modules folders that exist
    results = {}, -- the callback result of each request of a run
    body = "", -- the response body of the last request
    headers = "HTTP/1.1 200 OK\n",
    buf_dir = "/unit/project",
    js_built = true, -- the JavaScript support package is installed and built
    uuid = 0,
  }
  return new
end

local function curl_job(cmd, opts, on_exit)
  local url = cmd[#cmd]
  local reply = world.replies[url] or world.replies["*"] or {}
  table.insert(world.curl, { url = url, timeout = opts.timeout })
  table.insert(world.events, { kind = "request", url = url })

  -- vim.system ends a job at its timeout with status 124; the reply says when the server would answer.
  local timed_out = opts.timeout ~= nil and reply.delay_ms ~= nil and reply.delay_ms > opts.timeout
  world.body = reply.body or ""
  world.headers = reply.headers or world.headers

  local job = {
    code = timed_out and 124 or (reply.code or 0),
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

local function node_job(cmd, opts)
  local script = world.files[cmd[2]] or ""
  local node_path = opts.env and opts.env.NODE_PATH
  table.insert(world.node_runs, { script = cmd[2], node_path = node_path })
  table.insert(world.events, { kind = "node", script = cmd[2] })

  local reply = world.node_reply(script, node_path) or {}
  local job = { code = reply.code or 0, stdout = reply.stdout or "", stderr = reply.stderr or "" }

  return {
    wait = function()
      return job
    end,
  }
end

local function fake_system(cmd, opts, on_exit)
  if cmd[1] == JS.executables.node.path then return node_job(cmd, opts) end
  return curl_job(cmd, opts, on_exit)
end

local saved

local function install_doubles()
  world = new_world()
  saved = {
    js = JS.executables,
    options = CONFIG.options,
    session = DB.session.js_build_ver_repo,
    settings = DB.settings.js_build_ver_local,
  }

  JS.executables = {
    node = { exists = true, path = "/unit/bin/node" },
    pnpm = { exists = true, path = "/unit/bin/pnpm" },
  }
  DB.session.js_build_ver_repo = "1.0.0"
  DB.settings.js_build_ver_local = "1.0.0"
  DB.global_data.responses = {}
  DB.global_data.replay = nil

  stub(Logger, "log", function(message, level)
    table.insert(world.logs, { message = message, level = level })
    table.insert(world.events, { kind = "log", message = message, level = level })
  end)
  stub(Logger, "debug", function() end)

  stub(FS, "write_file", function(path, content)
    world.files[path] = content
    return true
  end)
  stub(FS, "read_file", function(path)
    if world.files[path] ~= nil then return world.files[path] end
    if world.sources[path] ~= nil then return world.sources[path] end
    if path == GLOBALS.BODY_FILE then return world.body end
    if path == GLOBALS.HEADERS_FILE then return world.headers end
    if path:match("/dist/[%w_]+%.js$") then return "// JavaScript support package\n" end
    return nil
  end)
  stub(FS, "file_exists", function(path)
    if path:match("/dist/[%w_]+%.js$") then return world.js_built end
    return world.exists[path] == true
  end)
  stub(FS, "read_json", function(path)
    if path:match("package%.json$") then return { version = "1.0.0" } end
    return nil
  end)
  stub(FS, "write_json", function()
    return true
  end)
  stub(FS, "delete_request_scripts_files", function() end)
  stub(FS, "delete_cached_files", function() end)
  stub(FS, "get_current_buffer_dir", function()
    return world.buf_dir
  end)
  stub(FS, "get_uuid", function()
    world.uuid = world.uuid + 1
    return "uuid-" .. world.uuid
  end)
  stub(FS, "get_request_scripts_variables_file_path", "/unit/vars/request.json")
  stub(FS, "get_global_scripts_variables_file_path", "/unit/vars/global.json")

  stub(vim.fs, "find", function(names, opts)
    local found = {}
    for _, dir in ipairs(ancestors(opts.path)) do
      for _, name in ipairs(names) do
        if world.dirs[dir .. "/" .. name] then table.insert(found, dir .. "/" .. name) end
      end
    end
    return found
  end)

  stub(ENV, "get_env", {})
  stub(INLAY, "show", function() end)
  stub(INLAY, "clear", function() end)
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

local function restore_doubles()
  JS.executables = saved.js
  CONFIG.options = saved.options
  DB.session.js_build_ver_repo = saved.session
  DB.settings.js_build_ver_local = saved.settings
  DB.global_data.responses = {}
  DB.global_data.replay = nil
  vim.g.kulala_js_installing = nil
end

-- Runs the requests as the editor runs a whole document, and waits until the expected number of requests has finished.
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

local function parse(lines)
  return (assert(DOCUMENT.get_document(lines, "api.http")))
end

local function last_response()
  local responses = DB.global_data.responses
  return responses[#responses]
end

local function logged(fragment, level)
  ---@param entry kulala.test.Notice
  return vim.iter(world.logs):any(function(entry)
    return (level == nil or entry.level == level) and tostring(entry.message):find(fragment, 1, true) ~= nil
  end)
end

local function doc(text)
  return parse(vim.iter(vim.split(text, "\n")):map(vim.trim):totable())
end

describe("Script errors and unreadable script files", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    install_doubles()
  end)

  after_each(function()
    snapshot:revert()
    restore_doubles()
  end)

  -- @scenario specs/behaviours/script-errors.feature: A Lua load or run error is shown as an error notice
  it("a Lua pre-request script with a syntax error shows an error notice that describes the Lua error", function()
    local requests = doc([[
      < {%
        -- lua
        client.log(
      %}

      GET https://api.example.com/broken
    ]])

    run(requests, 1)

    assert.is_true(logged("Error loading inline script", vim.log.levels.ERROR))
    assert.is_true(logged('[string "inline script"]', vim.log.levels.ERROR))
  end)

  -- @scenario specs/behaviours/script-errors.feature: JavaScript error output is shown as an error and in Script Output
  it("JavaScript error output is shown as an error notice and in Script Output", function()
    world.node_reply = function()
      return { code = 1, stderr = "Error: bad input\n" }
    end
    local requests = doc([[
      < {%
        throw new Error("bad input");
      %}

      GET https://api.example.com/bad
    ]])

    run(requests, 1)

    assert.is_true(logged("Errors while running JS script", vim.log.levels.ERROR))
    assert.is_true(logged("bad input", vim.log.levels.ERROR))
    assert.is_truthy(last_response().script_pre_output:find("bad input", 1, true))
  end)

  -- @scenario specs/behaviours/script-errors.feature: An unreadable script file logs an error and the request still runs
  it("an unreadable script file logs an error and the server still receives the request", function()
    local requests = doc([[
      < ./missing.lua

      GET https://api.example.com/still-sent
    ]])
    local path = requests[1].scripts.pre_request.files[1]

    run(requests, 1)

    assert.is_true(logged("Error reading script file " .. path, vim.log.levels.ERROR))
    assert.equal(1, #world.curl)
    assert.equal("https://api.example.com/still-sent", world.curl[1].url)
  end)

  -- @scenario specs/behaviours/script-errors.feature: A script error alone does not stop or fail a request
  it("a JavaScript pre-request script that throws does not stop the request or mark it failed", function()
    world.node_reply = function()
      return { code = 1, stderr = "Error: boom\n" }
    end
    local requests = doc([[
      < {%
        throw new Error("boom");
      %}

      GET https://api.example.com/after-error
    ]])

    local results = run(requests, 1)

    assert.is_true(logged("Errors while running JS script", vim.log.levels.ERROR))
    assert.equal(1, #world.curl)
    assert.equal("https://api.example.com/after-error", world.curl[1].url)
    assert.is_true(results[1].success)
    assert.is_true(last_response().status)
  end)
end)
