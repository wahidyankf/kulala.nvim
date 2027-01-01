local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT = require("kulala.parser.document")
local ENV = require("kulala.parser.env")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local INLAY = require("kulala.inlay")
local JS = require("kulala.parser.scripts.engines.javascript")
local Kulala = require("kulala")
local Logger = require("kulala.logger")
local UI = require("kulala.ui")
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

describe("Run status, replay, halting and request failures", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    install_doubles()
  end)

  after_each(function()
    snapshot:revert()
    restore_doubles()
  end)

  -- @scenario specs/behaviours/script-run.feature: Replay sends the last request again from any buffer
  it("replay sends the last request again after the editor moves to a different buffer", function()
    stub(UI, "open_default_view", function() end)
    local requests = doc([[
      GET https://api.example.com/last
    ]])
    run(requests, 1)
    assert.equal("https://api.example.com/last", world.curl[1].url)

    local other = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(other)

    Kulala.replay()
    vim.wait(3000, function()
      return #world.results >= 2
    end, 5)

    assert.equal(2, #world.curl)
    assert.equal("https://api.example.com/last", world.curl[2].url)
    vim.api.nvim_buf_delete(other, { force = true })
  end)

  -- @scenario specs/behaviours/script-run.feature: An HTTP status of 400 or more marks the request as failed
  it("an HTTP status of 399 is reported as successful", function()
    world.replies["*"] = { stats = '{"response_code": 399}' }

    local results = run(parse { "GET https://api.example.com/status" }, 1)

    assert.is_true(results[1].success)
    assert.is_true(last_response().status)
  end)

  -- @scenario specs/behaviours/script-run.feature: An HTTP status of 400 or more marks the request as failed
  it("an HTTP status of 400 is reported as failed", function()
    world.replies["*"] = { stats = '{"response_code": 400}' }

    local results = run(parse { "GET https://api.example.com/status" }, 1)

    assert.is_false(results[1].success)
    assert.is_false(last_response().status)
  end)

  -- @scenario specs/behaviours/script-run.feature: An HTTP status of 400 or more marks the request as failed
  it("an HTTP status of 500 is reported as failed", function()
    world.replies["*"] = { stats = '{"response_code": 500}' }

    local results = run(parse { "GET https://api.example.com/status" }, 1)

    assert.is_false(results[1].success)
    assert.is_false(last_response().status)
  end)

  -- @scenario specs/behaviours/script-run.feature: halt_on_error on by default stops the run at the first failed request
  it("with halt_on_error at its default the third request is not sent after the second fails", function()
    world.replies["https://api.example.com/two"] = { stats = '{"response_code": 500}' }
    local requests = doc([[
      GET https://api.example.com/one
      ###
      GET https://api.example.com/two
      ###
      GET https://api.example.com/three
    ]])

    local results = run(requests, 2)
    Waits.drain()

    assert.equal(2, #results)
    assert.is_true(results[1].success)
    assert.is_false(results[2].success)
    assert.equal(2, #world.curl)
    ---@param c kulala.test.CurlRun
    assert.is_false(vim.iter(world.curl):any(function(c)
      return c.url == "https://api.example.com/three"
    end))
  end)

  -- @scenario specs/behaviours/script-run.feature: halt_on_error set to false runs the remaining requests after a failure
  it("with halt_on_error false the third request is sent after the second fails", function()
    CONFIG.set { halt_on_error = false }
    world.replies["https://api.example.com/two"] = { stats = '{"response_code": 500}' }
    local requests = doc([[
      GET https://api.example.com/one
      ###
      GET https://api.example.com/two
      ###
      GET https://api.example.com/three
    ]])

    local results = run(requests, 3)

    assert.equal(3, #results)
    assert.equal(3, #world.curl)
    assert.equal("https://api.example.com/three", world.curl[3].url)
  end)

  -- @scenario specs/behaviours/script-run.feature: A timeout reports that the request timed out and exits with status 124
  it("a request that outlives its timeout reports the timeout and ends with status 124", function()
    CONFIG.set { request_timeout = 500 }
    world.replies["https://api.example.com/slow"] = { delay_ms = 2000 }

    local results = run(parse { "GET https://api.example.com/slow" }, 1)

    assert.equal(500, world.curl[1].timeout)
    -- The report keeps every error line. The notice shows the timeout at the default debug level.
    assert.is_truthy(last_response().errors:find("Request timed out (500 ms)", 1, true))
    assert.is_true(logged("Request timed out (500 ms)", vim.log.levels.ERROR))
    assert.equal(124, last_response().code)
    assert.is_false(results[1].success)
  end)

  -- @scenario specs/behaviours/script-run.feature: A failed request logs its URL, its line and the curl error text
  it("a failed request logs its URL, its line and the curl error text", function()
    local url = "http://127.0.0.1:9/"
    world.replies[url] = {
      code = 7,
      errors = "* Trying 127.0.0.1:9...\n* Failed to connect to 127.0.0.1 port 9\n"
        .. "curl: (7) Failed to connect to 127.0.0.1 port 9: Connection refused\n",
    }
    local requests = parse { "GET " .. url }

    run(requests, 1)

    local line = requests[1].request_line
    assert.is_true(logged("Errors in request " .. url .. " at line: " .. line, vim.log.levels.ERROR))
    assert.is_true(logged("curl: (7) Failed to connect to 127.0.0.1 port 9: Connection refused", vim.log.levels.ERROR))
  end)

  -- @scenario specs/behaviours/script-run.feature: A body over ui.max_response_size shows a size notice and the path to the full body
  it("a body over the maximum response size shows a size notice and the path to the full body", function()
    CONFIG.set { ui = { max_response_size = 1024 } }
    world.replies["*"] = { body = string.rep("x", 5 * 1024) }

    run(parse { "GET https://api.example.com/large" }, 1)

    assert.equal("The size of response is > 1Kb.\nPath to response: " .. GLOBALS.BODY_FILE, last_response().body)
  end)

  -- @scenario specs/behaviours/script-run.feature: An empty body shows No response body and points to the Verbose output
  it("an empty body shows No response body and points to the Verbose output", function()
    world.replies["*"] = { body = "", stats = '{"response_code": 204}' }

    run(parse { "GET https://api.example.com/empty" }, 1)

    local body = last_response().body
    assert.is_truthy(body:find("No response body", 1, true))
    assert.is_truthy(body:find("Verbose output", 1, true))
  end)

  -- @scenario specs/behaviours/script-run.feature: The accept chunked setting shows each chunk as it arrives
  it("a request marked accept chunked is answered on its first chunk, before the server ends the response", function()
    -- the curl job stays open until the test ends it, as a server that is still sending chunks
    local open_job
    stub(vim, "system", function(cmd, opts, on_exit)
      if cmd[1] == JS.executables.node.path then return node_job(cmd, opts) end
      open_job = { cmd = cmd, opts = opts, on_exit = on_exit }
      return {
        wait = function()
          return { code = 0 }
        end,
      }
    end)
    world.body = "Body 1"
    world.exists[GLOBALS.BODY_FILE] = true

    local results = {}
    CMD.run_parser(
      doc([[
      # @accept chunked
      GET https://api.example.com/chunked
    ]]),
      0,
      function(success, _, line)
        table.insert(results, { success = success, line = line })
        return true
      end
    )
    vim.wait(1000, function()
      return open_job ~= nil
    end, 5)
    assert.is_true(vim.tbl_contains(open_job.cmd, "-N"))

    -- curl reports the connection on stderr; the first chunk is already in the body file
    open_job.opts.stderr(nil, "Connected..\n")
    vim.wait(1000, function()
      return #results >= 1
    end, 5)

    assert.equal(1, #results)
    assert.is_nil(results[1].success)
    assert.is_truthy(last_response().body:find("Body 1", 1, true))

    open_job.on_exit { code = 0, stdout = '{"response_code": 200}' }
    vim.wait(1000, function()
      return #results >= 2
    end, 5)
    assert.is_true(results[2].success)
  end)
end)
