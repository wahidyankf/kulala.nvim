local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local kulala = require("kulala")

local h = require("test_helper")
local replace = require("test_helper.replace").replace

-- Real temp files and real script processes: node runs the request scripts, and the curl command is the stubbed one.
local function last_response()
  return DB.global_data.responses[#DB.global_data.responses]
end

local function new_dir(name)
  local dir = vim.fn.tempname() .. "-" .. name
  vim.fn.mkdir(dir .. "/api", "p")
  return dir
end

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

describe("script execution, integration", function()
  local curl, system, output, dir, saved_options

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    -- the marker shows where the request is sent, among the printed script output
    system.opts.on_call = function(sys)
      vim.print("<<request sent>>")
      curl.request(sys)
    end
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
    DB.global_data.responses = {}
    dir = new_dir("script-execution")
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.fn.delete(dir, "rf")
  end)

  -- The request file must exist on disk, or the plugin takes the working directory as the request folder.
  local function request_buf(lines, path)
    write_lines(path, lines)
    h.create_buf(lines, path)
  end

  local function run_and_wait(n)
    DB.set_current_buffer() -- the request's own buffer, so its folder is the script folder
    kulala.run()
    vim.wait(5000, function()
      return #DB.global_data.responses >= n and curl.requests_no >= n
    end, 10)
  end

  -- @scenario specs/behaviours/script-execution.feature: Pre-request scripts run before the request and post-request scripts after it
  it("the pre-request output is printed before the request is sent and the post-request output after it", function()
    request_buf({
      "< {%",
      "  -- lua",
      '  client.log("before");',
      "%}",
      "",
      "GET http://localhost:3001/order",
      "",
      "> {%",
      "  -- lua",
      '  client.log("after");',
      "%}",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.equal(1, curl.requests_no)
    local text = table.concat(output.log, "\n")
    local before = text:find('"before"', 1, true)
    local request = text:find("<<request sent>>", 1, true)
    local after = text:find('"after"', 1, true)
    assert.is_truthy(before and request and after)
    assert.is_true(before < request)
    assert.is_true(request < after)
  end)

  -- @scenario specs/behaviours/script-execution.feature: An inline script runs as Lua after a first line of -- lua and as JavaScript otherwise
  it("an inline Lua script with a first line of -- lua shows AB in Script Output", function()
    request_buf({
      "< {%",
      "  -- lua",
      '  client.log(("ab"):upper())',
      "%}",
      "",
      "GET http://localhost:3001/upper",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_truthy(last_response().script_pre_output:find("AB", 1, true))
  end)

  -- @scenario specs/behaviours/script-execution.feature: An inline script runs as Lua after a first line of -- lua and as JavaScript otherwise
  it("an inline script without a first line of -- lua runs in node and shows AB in Script Output", function()
    request_buf({
      "< {%",
      '  client.log("ab".toUpperCase());',
      "%}",
      "",
      "GET http://localhost:3001/upper",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_truthy(last_response().script_pre_output:find("AB", 1, true))
  end)

  -- @scenario specs/behaviours/script-execution.feature: A script file runs as Lua when it ends in .lua and as JavaScript otherwise
  it("a script file ending in .lua runs as Lua and shows AB in Script Output", function()
    write_lines(dir .. "/api/helper.lua", { 'client.log(("ab"):upper())' })
    request_buf({
      "< ./helper.lua",
      "",
      "GET http://localhost:3001/upper",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_truthy(last_response().script_pre_output:find("AB", 1, true))
  end)

  -- @scenario specs/behaviours/script-execution.feature: A script file runs as Lua when it ends in .lua and as JavaScript otherwise
  it("a script file ending in .js runs in node and shows AB in Script Output", function()
    write_lines(dir .. "/api/helper.js", { 'client.log("ab".toUpperCase());' })
    request_buf({
      "< ./helper.js",
      "",
      "GET http://localhost:3001/upper",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_truthy(
      last_response().script_pre_output:find("AB", 1, true),
      vim.inspect {
        out = last_response().script_pre_output,
        err = last_response().errors,
        files = vim.fn.glob(dir .. "/api/*", false, true),
      }
    )
  end)

  -- @scenario specs/behaviours/script-execution.feature: JavaScript scripts stop with an install error when node or pnpm is missing
  it("a JavaScript script stops with an install error when node is missing from PATH", function()
    local saved_path = vim.env.PATH
    local empty = dir .. "/empty-bin"
    vim.fn.mkdir(empty, "p")
    -- the engine looks node and pnpm up when it loads, so it is loaded again with an empty PATH
    local engine_name = "kulala.parser.scripts.engines.javascript"
    local original = package.loaded[engine_name]
    package.loaded[engine_name] = nil
    vim.env.PATH = empty
    local ok, fresh = pcall(require, engine_name)
    vim.env.PATH = saved_path
    package.loaded[engine_name] = original

    assert.is_true(ok)
    assert.is_false(fresh.executables.node.exists)
    fresh.run("pre_request", { inline = { 'client.log("ab")' }, files = {}, priority = "inline" })

    assert.is_true(vim.iter(output.log):any(function(line)
      return tostring(line):find("node not found, please install nodejs", 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/script-execution.feature: JavaScript scripts stop with an install error when node or pnpm is missing
  it("a JavaScript script stops with an install error when pnpm is missing from PATH", function()
    local saved_path = vim.env.PATH
    local bin = dir .. "/node-only-bin"
    vim.fn.mkdir(bin, "p")
    write_lines(bin .. "/node", { "#!/bin/sh", "exit 0" })
    vim.fn.setfperm(bin .. "/node", "rwxr-xr-x")
    -- the engine looks node and pnpm up when it loads, so it is loaded again with a PATH that holds node only
    local engine_name = "kulala.parser.scripts.engines.javascript"
    local original = package.loaded[engine_name]
    package.loaded[engine_name] = nil
    vim.env.PATH = bin
    local ok, fresh = pcall(require, engine_name)
    vim.env.PATH = saved_path
    package.loaded[engine_name] = original

    assert.is_true(ok)
    assert.is_true(fresh.executables.node.exists)
    assert.is_false(fresh.executables.pnpm.exists)
    fresh.run("pre_request", { inline = { 'client.log("ab")' }, files = {}, priority = "inline" })

    assert.is_true(vim.iter(output.log):any(function(line)
      return tostring(line):find("pnpm not found, please install pnpm", 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/script-execution.feature: Inline and file scripts of one phase run in the order they are written
  it("inline and file scripts of one phase print first, second and third in that order", function()
    write_lines(dir .. "/api/helper.lua", { 'client.log("second")' })
    request_buf({
      "< {%",
      "  -- lua",
      '  client.log("first")',
      "%}",
      "< ./helper.lua",
      "< {%",
      '  client.log("third")',
      "%}",
      "",
      "GET http://localhost:3001/order",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.equal('"first"\n"second"\n"third"\n', last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: A JavaScript script loads a package from the nearest node_modules folder above it
  it("a JavaScript script loads greet from the node_modules folder above the request file", function()
    write_lines(dir .. "/node_modules/greet/index.js", { 'module.exports = "Hello from greet";' })
    request_buf({
      "< {%",
      '  client.log(require("greet"));',
      "%}",
      "",
      "GET http://localhost:3001/greet",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_truthy(last_response().script_pre_output:find("Hello from greet", 1, true))
  end)

  -- @scenario specs/behaviours/script-execution.feature: The node_path_resolver setting picks the module folder for JavaScript scripts
  it("the node_path_resolver setting picks the folder that holds greet", function()
    write_lines(dir .. "/node_modules/greet/index.js", { 'module.exports = "Wrong greet";' })
    write_lines(dir .. "/packages/greet/index.js", { 'module.exports = "Hello from the resolver";' })
    CONFIG.set {
      scripts = {
        node_path_resolver = function()
          return dir .. "/packages"
        end,
      },
    }
    request_buf({
      "< {%",
      '  client.log(require("greet"));',
      "%}",
      "",
      "GET http://localhost:3001/greet",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_truthy(last_response().script_pre_output:find("Hello from the resolver", 1, true))
    assert.is_nil(last_response().script_pre_output:find("Wrong greet", 1, true))
  end)

  -- @scenario specs/behaviours/script-execution.feature: The first JavaScript run installs and builds its support package with progress shown
  it(
    "the first JavaScript run installs and builds the support package with progress shown, then runs the script",
    function()
      local cmd = require("kulala.cmd")
      local saved_path = vim.env.PATH
      local engine_name = "kulala.parser.scripts.engines.javascript"
      local original = package.loaded[engine_name]
      local settings = DB.settings.js_build_ver_local
      local log = dir .. "/pnpm.log"
      local fake_bin = dir .. "/fake-bin"
      -- The engine loaded here builds in its own build directory. The request files stay where the rest of the suite
      -- reads them, so only the build directory is redirected while the module loads.
      local FS = require("kulala.utils.fs")
      local shared_build = FS.get_tmp_scripts_build_dir
      local own_build = dir .. "/build"
      local shared_dist = shared_build() .. "/dist"

      -- A fake pnpm records each call, uses no network, and builds by copying the bundles that the suite already has
      -- into the build directory it is given (pnpm --dir DIR run build).
      write_lines(fake_bin .. "/pnpm", {
        "#!/bin/sh",
        'echo "$*" >> "' .. log .. '"',
        'case "$*" in *"run build"*) mkdir -p "$2/dist" && cp "'
          .. shared_dist
          .. '/pre_request.js" "'
          .. shared_dist
          .. '/post_request.js" "$2/dist/" ;; esac',
        "exit 0",
      })
      vim.fn.setfperm(fake_bin .. "/pnpm", "rwxr-xr-x")
      vim.env.PATH = fake_bin .. ":" .. saved_path
      replace(FS, "get_tmp_scripts_build_dir", function()
        return own_build
      end)
      package.loaded[engine_name] = nil
      local ok, fresh = pcall(require, engine_name)
      FS.get_tmp_scripts_build_dir = shared_build
      vim.env.PATH = saved_path
      package.loaded[engine_name] = original
      assert.is_true(ok)
      assert.equal(fake_bin .. "/pnpm", fresh.executables.pnpm.path)

      local pause = cmd.queue.pause
      local resume = cmd.queue.resume
      local resumed = false
      cmd.queue.pause = function() end
      cmd.queue.resume = function()
        resumed = true
      end

      DB.settings.js_build_ver_local = nil
      local data = { inline = { 'client.log("ready");' }, files = {}, priority = "inline" }
      fresh.run("pre_request", data)
      vim.wait(5000, function()
        return resumed
      end, 10)
      fresh.run("pre_request", data)

      cmd.queue.pause = pause
      cmd.queue.resume = resume
      DB.settings.js_build_ver_local = settings

      assert.is_true(resumed)
      local calls = vim.fn.readfile(log)
      assert.is_true(#calls >= 2)
      assert.is_truthy(calls[1]:find("install --frozen-lockfile", 1, true))
      assert.is_truthy(calls[2]:find("run build", 1, true))
      assert.is_true(vim.iter(output.log):any(function(line)
        return tostring(line):find("Javascript dependencies installed", 1, true) ~= nil
      end))
      assert.is_true(vim.iter(output.log):any(function(line)
        return tostring(line):find("ready", 1, true) ~= nil
      end))
    end
  )
end)
