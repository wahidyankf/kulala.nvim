-- End-to-end examples for specs/behaviours/script-execution.feature. Scripts run for real: Lua inside the plugin, and
-- JavaScript in a real node process. Each request goes to a loopback server that the test starts.
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: script order, runtimes and node", function()
  local server, scratch

  before_each(function()
    S.fresh {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/script-execution.feature: Pre-request scripts run before the request and post-request scripts after it
  it("prints before before the request is sent and after once the response arrives", function()
    -- the response is held for 400 ms, so the test sees the request arrive before the response
    server = S.start_server { ["GET /order"] = { status = 200, body = "{}", delay_ms = 400 } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        "  -- lua",
        '  client.log("before");',
        "%}",
        "",
        "GET " .. server.url("/order"),
        "",
        "> {%",
        "  -- lua",
        '  client.log("after");',
        "%}",
      },
    }, "api/request.http")

    kulala.run()
    helper.wait_for("the server to receive the request", function()
      return #server.requests == 1
    end)

    local at_arrival = S.messages()
    assert.is_truthy(at_arrival:find('"before"', 1, true), at_arrival)
    assert.is_falsy(at_arrival:find('"after"', 1, true), at_arrival)

    S.wait_settled(1)
    local text = S.messages()
    assert.is_truthy(text:find('"after"', 1, true), text)
    assert.is_true(text:find('"before"', 1, true) < text:find('"after"', 1, true))
  end)

  local inline_rows = {
    { opening = "a first line of -- lua", lua = true, code = '  client.log(("ab"):upper())' },
    { opening = "no first line of -- lua", lua = false, code = '  client.log("ab".toUpperCase())' },
  }
  for _, row in ipairs(inline_rows) do
    -- @scenario specs/behaviours/script-execution.feature: An inline script runs as Lua after a first line of -- lua and as JavaScript otherwise
    it("an inline script with " .. row.opening .. " shows AB in Script Output", function()
      server = S.start_server { ["GET /upper"] = { status = 200, body = "{}" } }
      local lines = { "< {%" }
      if row.lua then lines[#lines + 1] = "  -- lua" end
      lines[#lines + 1] = row.code
      vim.list_extend(lines, { "%}", "", "GET " .. server.url("/upper") })
      scratch = S.open_scratch({ ["api/request.http"] = lines }, "api/request.http")

      kulala.run()
      S.wait_settled(1)

      assert.is_truthy(S.last_response().script_pre_output:find("AB", 1, true))
    end)
  end

  local file_rows = {
    { file = "helper.lua", code = '    client.log(("ab"):upper())' },
    { file = "helper.js", code = 'client.log("ab".toUpperCase());' },
  }
  for _, row in ipairs(file_rows) do
    -- @scenario specs/behaviours/script-execution.feature: A script file runs as Lua when it ends in .lua and as JavaScript otherwise
    it("a script file named " .. row.file .. " shows AB in Script Output", function()
      server = S.start_server { ["GET /upper"] = { status = 200, body = "{}" } }
      scratch = S.open_scratch({
        ["api/" .. row.file] = { row.code },
        ["api/request.http"] = { "< ./" .. row.file, "", "GET " .. server.url("/upper") },
      }, "api/request.http")

      kulala.run()
      S.wait_settled(1)

      assert.is_truthy(S.last_response().script_pre_output:find("AB", 1, true), S.last_response().script_pre_output)
    end)
  end

  -- @scenario specs/behaviours/script-execution.feature: Inline and file scripts of one phase run in the order they are written
  it("inline and file scripts of one phase print first, second and third in that order", function()
    server = S.start_server { ["GET /order"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/helper.lua"] = { 'client.log("second")' },
      ["api/request.http"] = {
        "< {%",
        "  -- lua",
        '  client.log("first")',
        "%}",
        "< ./helper.lua",
        "< {%",
        '  client.log("third")',
        "%}",
        "",
        "GET " .. server.url("/order"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal('"first"\n"second"\n"third"\n', S.last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-execution.feature: A JavaScript script loads a package from the nearest node_modules folder above it
  it("a JavaScript script loads greet from the node_modules folder above the request file", function()
    server = S.start_server { ["GET /greet"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["node_modules/greet/index.js"] = { 'module.exports = "Hello from greet";' },
      ["api/request.http"] = {
        "< {%",
        '  client.log(require("greet"));',
        "%}",
        "",
        "GET " .. server.url("/greet"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_truthy(S.last_response().script_pre_output:find("Hello from greet", 1, true))
  end)

  -- @scenario specs/behaviours/script-execution.feature: The node_path_resolver setting picks the module folder for JavaScript scripts
  it("the node_path_resolver setting picks the folder that holds greet", function()
    local root_of = {}
    S.fresh {
      scripts = {
        node_path_resolver = function()
          return root_of.root .. "/packages"
        end,
      },
    }
    server = S.start_server { ["GET /greet"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["packages/greet/index.js"] = { 'module.exports = "Hello from the resolver";' },
      ["api/request.http"] = {
        "< {%",
        '  client.log(require("greet"));',
        "%}",
        "",
        "GET " .. server.url("/greet"),
      },
    }, "api/request.http")
    root_of.root = scratch

    kulala.run()
    S.wait_settled(1)

    assert.is_truthy(S.last_response().script_pre_output:find("Hello from the resolver", 1, true))
  end)

  -- @scenario specs/behaviours/script-execution.feature: JavaScript scripts stop with an install error when node or pnpm is missing
  it("a JavaScript script stops with an install error when node is missing from PATH", function()
    server = S.start_server { ["GET /ok"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", '  client.log("ran");', "%}", "", "GET " .. server.url("/ok") },
    }, "api/request.http")

    -- a PATH with curl and no node: the child Neovim looks the tools up again when it loads the plugin
    local bin = scratch .. "/bin-without-node"
    vim.fn.mkdir(bin, "p")
    vim.uv.fs_symlink(vim.fn.exepath("curl"), bin .. "/curl")
    local out = scratch .. "/child-messages.txt"
    helper.track(S.run_in_child(scratch .. "/api/request.http", bin, out))

    helper.wait_for("the child Neovim to finish its run", function()
      return vim.uv.fs_stat(out) ~= nil
    end, 30000)

    local text = S.read(out)
    assert.is_truthy(text:find("node not found, please install nodejs", 1, true), text)
    assert.is_nil(text:find('"ran"', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-execution.feature: JavaScript scripts stop with an install error when node or pnpm is missing
  it("a JavaScript script stops with an install error when pnpm is missing from PATH", function()
    server = S.start_server { ["GET /ok"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", '  client.log("ran");', "%}", "", "GET " .. server.url("/ok") },
    }, "api/request.http")

    -- a PATH with curl and node and no pnpm: the child Neovim looks the tools up again when it loads the plugin
    local bin = scratch .. "/bin-without-pnpm"
    vim.fn.mkdir(bin, "p")
    vim.uv.fs_symlink(vim.fn.exepath("curl"), bin .. "/curl")
    vim.uv.fs_symlink(vim.fn.exepath("node"), bin .. "/node")
    local out = scratch .. "/child-messages.txt"
    helper.track(S.run_in_child(scratch .. "/api/request.http", bin, out))

    helper.wait_for("the child Neovim to finish its run", function()
      return vim.uv.fs_stat(out) ~= nil
    end, 30000)

    local text = S.read(out)
    assert.is_truthy(text:find("pnpm not found, please install pnpm", 1, true), text)
    assert.is_nil(text:find('"ran"', 1, true), text)
  end)
end)
