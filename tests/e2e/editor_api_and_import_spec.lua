-- End-to-end examples for the plugin API, the import and export commands, the environments and session state. Each test
-- drives the plugin's own functions in this Neovim. Requests go through the real curl to a loopback server, and the
-- collections are real files written and read on disk.
local Api = require("kulala.api")
local CMD = require("kulala.cmd")
local DB = require("kulala.db")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: plugin API, import and export, environments and session state", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    if server then server.stop() end
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: after_request callbacks receive the headers, body and response
  it("passes the response to an after_request callback registered through the plugin API", function()
    server =
      helper.start_server { ["GET /ok"] = { status = 200, headers = { ["X-Trace"] = "42" }, body = "callback-body" } }
    scratch = helper.open_http_file { "GET " .. server.url("/ok") }
    local received = {}
    Api.on("after_request", function(...)
      received = { ... }
    end)

    kulala.run()
    helper.wait_for("the callback to run", function()
      return #received > 0 and CMD.queue.status ~= "running"
    end)

    assert.is_truthy(vim.inspect(received):find("callback-body", 1, true))
    assert.is_truthy(vim.inspect(received):find("X-Trace", 1, true))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Importing a collection creates http requests
  it("imports a Postman collection file into HTTP request text", function()
    scratch = helper.open_http_file { "# placeholder" }
    local collection = scratch .. "/shop.json"
    vim.fn.writefile({
      '{ "info": { "name": "Shop", '
        .. '"schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json" }, '
        .. '"item": [ { "name": "A", "request": { "method": "GET", '
        .. '"url": { "raw": "https://api.example.com/a" } } }, '
        .. '{ "name": "B", "request": { "method": "GET", "url": { "raw": "https://api.example.com/b" } } } ] }',
    }, collection)

    require("kulala.formatter.fmt").convert("postman", collection)

    local converted = table.concat(vim.fn.readfile(scratch .. "/shop.http"), "\n")
    assert.is_truthy(converted:find("https://api.example.com/a", 1, true))
    assert.is_truthy(converted:find("https://api.example.com/b", 1, true))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Exporting writes every request to a Postman collection
  it("exports the current buffer to a Postman collection that lists both requests", function()
    scratch =
      helper.open_http_file { "### A", "GET https://api.example.com/a", "", "### B", "GET https://api.example.com/b" }

    require("kulala.cmd.export").export_requests()

    local written = table.concat(vim.fn.readfile(scratch .. "/request.json"), "\n")
    assert.is_truthy(
      written:find('"https://api.example.com/a"', 1, true) or written:find('"raw":"https://api.example.com/a"', 1, true)
    )
    assert.is_truthy(written:find("https://api.example.com/b", 1, true))
  end)

  -- @scenario specs/behaviours/editor-session-state.feature: Clearing cached files deletes saved responses, request data and scripts
  it("deletes the saved responses after the user clears the cached files", function()
    server = helper.start_server { ["GET /ok"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file { "GET " .. server.url("/ok") }
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for("the response", function()
      return #DB.global_data.responses > before and CMD.queue.status ~= "running"
    end)
    local tmp = require("kulala.utils.fs").get_plugin_tmp_dir()
    assert.is_true(#vim.fn.glob(tmp .. "/*", false, true) > 0)

    kulala.clear_cached_files()

    -- the folders are the harness's links to the formatter and script builds; the files are the saved data
    local left = vim
      .iter(vim.fn.glob(tmp .. "/*", false, true))
      ---@param path string
      :filter(function(path)
        return vim.fn.isdirectory(path) == 0 and not path:find("cookies.txt", 1, true)
      end)
      :totable()
    assert.are.same({}, left)
  end)

  -- @scenario specs/behaviours/editor-environments.feature: A request uses the chosen environment or the default when none is chosen
  it("uses the environment named in the environment file for each choice", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "{}" } }
    helper.fresh_state { default_env = "dev" }
    scratch = helper.open_http_file { "GET http://{{host}}/status" }
    vim.fn.writefile(
      { '{"dev": {"host": "127.0.0.1:1"}, "prod": {"host": "127.0.0.1:' .. server.port .. '"}}' },
      scratch .. "/http-client.env.json"
    )
    helper.fresh_state { default_env = "prod" }
    vim.cmd("edit " .. vim.fn.fnameescape(scratch .. "/request.http"))

    kulala.run()
    helper.wait_for("the response", function()
      return #server.requests >= 1 and CMD.queue.status ~= "running"
    end)

    assert.are.same(
      { "GET /status" },
      (function()
        return vim.tbl_map(
          ---@param r kulala.test.ReceivedRequest
          function(r)
            return r.method .. " " .. r.target
          end,
          server.requests
        )
      end)()
    )
  end)
end)
