local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT = require("kulala.parser.document")
local ENV = require("kulala.parser.env")
local FS = require("kulala.utils.fs")
local Float = require("kulala.ui.float")
local GLOBALS = require("kulala.globals")
local INLAY = require("kulala.inlay")
local JS = require("kulala.parser.scripts.engines.javascript")
local Logger = require("kulala.logger")
local Shell = require("kulala.cmd.shell_utils")
local Waits = require("unit.waits")
-- Loaded before any test: the hermetic helper refuses a module read during a test.
require("kulala.parser.string_variables_parser")

-- Every boundary of a request run is doubled: the Node process and the curl process (both through vim.system), the
-- files the plugin reads and writes, the buffer directory, the node_modules folders and the log sink. Nothing reaches
-- the machine.
local world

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
  return {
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
end

local function step(text)
  table.insert(world.events, { kind = "step", text = text })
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

local function index_of(predicate)
  for i, event in ipairs(world.events) do
    if predicate(event) then return i end
  end
end

local function doc(text)
  return parse(vim.iter(vim.split(text, "\n")):map(vim.trim):totable())
end

describe("Script execution order and runtimes", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    install_doubles()
  end)

  after_each(function()
    snapshot:revert()
    restore_doubles()
  end)

  -- @scenario specs/behaviours/script-execution.feature: Pre-request scripts run before the request and post-request scripts after it
  it(
    "prints the pre-request output before the request is sent and the post-request output after the response",
    function()
      local requests = doc([[
      < {%
        -- lua
        client.log("before")
      %}

      GET https://api.example.com/order

      > {%
        -- lua
        client.log("after")
      %}
    ]])

      run(requests, 1)

      local before = index_of(function(e)
        return e.kind == "log" and e.message == '"before"'
      end)
      local sent = index_of(function(e)
        return e.kind == "request"
      end)
      local after = index_of(function(e)
        return e.kind == "log" and e.message == '"after"'
      end)

      assert.is_truthy(before and sent and after, vim.inspect(world.events))
      assert.is_true(before < sent)
      assert.is_true(sent < after)
      assert.equal(1, #world.curl)
    end
  )

  -- @scenario specs/behaviours/script-execution.feature: An inline script runs as Lua after a first line of -- lua and as JavaScript otherwise
  it("an inline script with a first line of -- lua runs as Lua and shows AB", function()
    local requests = doc([[
      < {%
        -- lua
        client.log(("ab"):upper())
      %}

      GET https://api.example.com/upper
    ]])

    run(requests, 1)

    assert.equal('"AB"\n', last_response().script_pre_output)
    assert.is_false(logged("Errors while running JS script"))
  end)

  -- @scenario specs/behaviours/script-execution.feature: An inline script runs as Lua after a first line of -- lua and as JavaScript otherwise
  it("an inline script without a first line of -- lua runs as JavaScript and shows AB", function()
    world.node_reply = function()
      return { stdout = "AB\n" }
    end
    local requests = doc([[
      < {%
        client.log("ab".toUpperCase())
      %}

      GET https://api.example.com/upper
    ]])

    run(requests, 1)

    assert.equal(1, #world.node_runs)
    assert.is_truthy(world.files[world.node_runs[1].script]:find('client.log("ab".toUpperCase())', 1, true))
    assert.equal("AB\n", last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: A script file runs as Lua when it ends in .lua and as JavaScript otherwise
  it("a script file ending in .lua runs as Lua and shows AB", function()
    local requests = doc([[
      < helper.lua

      GET https://api.example.com/upper
    ]])
    local path = requests[1].scripts.pre_request.files[1]
    world.sources[path] = 'client.log(("ab"):upper())'

    run(requests, 1)

    assert.equal(0, #world.node_runs)
    assert.equal('"AB"\n', last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: A script file runs as Lua when it ends in .lua and as JavaScript otherwise
  it("a script file ending in .js runs as JavaScript and shows AB", function()
    world.node_reply = function()
      return { stdout = "AB\n" }
    end
    local requests = doc([[
      < helper.js

      GET https://api.example.com/upper
    ]])
    local path = requests[1].scripts.pre_request.files[1]
    world.sources[path] = 'client.log("ab".toUpperCase())'
    world.exists[path] = true

    run(requests, 1)

    -- the file script runs in its own node process
    ---@param node_run kulala.test.NodeRun
    assert.is_truthy(vim.iter(world.node_runs):any(function(node_run)
      return world.files[node_run.script]:find('client.log("ab".toUpperCase())', 1, true)
    end))
    assert.equal("AB\n", last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: Inline and file scripts of one phase run in the order they are written
  it("inline and file scripts of one phase print first, second and third in that order", function()
    local requests = doc([[
      < {%
        -- lua
        client.log("first")
      %}
      < helper.lua
      < {%
        client.log("third")
      %}

      GET https://api.example.com/order
    ]])
    world.sources[requests[1].scripts.pre_request.files[1]] = 'client.log("second")'

    run(requests, 1)

    assert.equal('"first"\n"second"\n"third"\n', last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: Inline and file scripts of one phase run in the order they are written
  it("JavaScript inline and file scripts of one phase print first, second and third in that order", function()
    world.node_reply = function(script)
      return { stdout = script:match('client%.log%("(%a+)"%);') .. "\n" }
    end
    local requests = doc([[
      < {%
        client.log("first");
      %}
      < helper.js
      < {%
        client.log("third");
      %}

      GET https://api.example.com/order
    ]])
    local path = requests[1].scripts.pre_request.files[1]
    world.sources[path] = 'client.log("second");'
    world.exists[path] = true

    run(requests, 1)

    assert.equal("first\nsecond\nthird\n", last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: Inline and file scripts of one phase run in the order they are written
  it("Lua inline and file scripts of one phase run in the order they are written after the response", function()
    local requests = doc([[
      GET https://api.example.com/order

      > {%
        -- lua
        client.log("first")
      %}
      > helper.lua
      > {%
        client.log("third")
      %}
    ]])
    world.sources[requests[1].scripts.post_request.files[1]] = 'client.log("second")'

    run(requests, 1)

    assert.equal('"first"\n"second"\n"third"\n', last_response().script_post_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: Inline and file scripts of one phase run in the order they are written
  it("JavaScript inline and file scripts of one phase run in the order they are written after the response", function()
    world.node_reply = function(script)
      return { stdout = script:match('client%.log%("(%a+)"%);') .. "\n" }
    end
    local requests = doc([[
      GET https://api.example.com/order

      > {%
        client.log("first");
      %}
      > helper.js
      > {%
        client.log("third");
      %}
    ]])
    local path = requests[1].scripts.post_request.files[1]
    world.sources[path] = 'client.log("second");'
    world.exists[path] = true

    run(requests, 1)

    assert.equal("first\nsecond\nthird\n", last_response().script_post_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: A JavaScript script loads a package from the nearest node_modules folder above it
  it("a JavaScript script loads greet from the node_modules folder above the request file", function()
    world.buf_dir = "/unit/project/api"
    world.dirs["/unit/project/node_modules"] = true
    world.packages["/unit/project/node_modules"] = { greet = "Hello from greet" }
    world.node_reply = function(script, node_path)
      local package = world.packages[node_path or ""] or {}
      if not script:find('require("greet")', 1, true) then return { code = 1, stderr = "unexpected script\n" } end
      if not package.greet then return { code = 1, stderr = "Error: Cannot find module 'greet'\n" } end
      return { stdout = package.greet .. "\n" }
    end
    local requests = doc([[
      < {%
        client.log(require("greet"))
      %}

      GET https://api.example.com/greet
    ]])

    run(requests, 1)

    assert.equal("/unit/project/node_modules", world.node_runs[1].node_path)
    assert.equal("Hello from greet\n", last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: The node_path_resolver setting picks the module folder for JavaScript scripts
  it("the node_path_resolver setting picks the folder that holds greet", function()
    CONFIG.set {
      scripts = {
        node_path_resolver = function()
          return "/unit/packages/greet-dir"
        end,
      },
    }
    world.packages["/unit/packages/greet-dir"] = { greet = "Hello from the resolver" }
    world.node_reply = function(_, node_path)
      local package = world.packages[node_path or ""] or {}
      if not package.greet then return { code = 1, stderr = "Error: Cannot find module 'greet'\n" } end
      return { stdout = package.greet .. "\n" }
    end
    local requests = doc([[
      < {%
        client.log(require("greet"))
      %}

      GET https://api.example.com/greet
    ]])

    run(requests, 1)

    assert.equal("/unit/packages/greet-dir", world.node_runs[1].node_path)
    assert.equal("Hello from the resolver\n", last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: JavaScript scripts stop with an install error when node or pnpm is missing
  it("a JavaScript script stops with an install error when node is missing and prints nothing", function()
    JS.executables.node.exists = false
    local requests = doc([[
      < {%
        client.log("ab".toUpperCase())
      %}

      GET https://api.example.com/upper
    ]])

    run(requests, 1)

    assert.is_true(logged("node not found, please install nodejs", vim.log.levels.ERROR))
    assert.equal(0, #world.node_runs)
    assert.equal("", last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: JavaScript scripts stop with an install error when node or pnpm is missing
  it("a JavaScript script stops with an install error when pnpm is missing and prints nothing", function()
    JS.executables.pnpm.exists = false
    local requests = doc([[
      < {%
        client.log("ab".toUpperCase())
      %}

      GET https://api.example.com/upper
    ]])

    run(requests, 1)

    assert.is_true(logged("pnpm not found, please install pnpm", vim.log.levels.ERROR))
    assert.equal(0, #world.node_runs)
    assert.equal("", last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: The first JavaScript run installs and builds its support package with progress shown
  it("the first JavaScript run installs and builds the support package, then runs the script", function()
    world.js_built = false
    DB.settings.js_build_ver_local = nil
    stub(FS, "delete_dir", function()
      return true
    end)
    stub(FS, "copy_dir", function()
      step("copy support package")
    end)
    stub(Float, "create_progress_float", function(text)
      step("progress: " .. text)
      return {
        hide = function()
          step("progress hidden")
        end,
      }
    end)
    stub(Shell, "run", function(cmd, _, callback)
      step(vim.tbl_contains(cmd, "install") and "pnpm install" or "pnpm run build")
      vim.schedule(function()
        if cmd[#cmd] == "build" then world.js_built = true end
        callback { code = 0 }
      end)
      return { wait = function() end }
    end)
    stub(CMD.queue, "pause", function()
      step("queue paused")
    end)
    stub(CMD.queue, "resume", function()
      step("queue resumed")
    end)

    local data = { inline = { 'client.log("ready")' }, files = {}, priority = "inline" }
    assert.is_nil(JS.run("pre_request", data))
    assert.equal(0, #world.node_runs)

    vim.wait(3000, function()
      return index_of(function(e)
        return e.kind == "step" and e.text == "queue resumed"
      end) ~= nil
    end, 5)

    JS.run("pre_request", data)

    local install = index_of(function(e)
      return e.kind == "step" and e.text == "pnpm install"
    end)
    local build = index_of(function(e)
      return e.kind == "step" and e.text == "pnpm run build"
    end)
    local progress = index_of(function(e)
      return e.kind == "step" and e.text:find("^progress: Installing")
    end)
    local node = index_of(function(e)
      return e.kind == "node"
    end)

    assert.is_truthy(progress and install and build and node)
    assert.is_true(progress < install)
    assert.is_true(install < build)
    assert.is_true(build < node)
    assert.is_true(logged("Javascript dependencies not found or are out of date."))
    assert.is_true(logged("Javascript dependencies installed"))
  end)
end)
