-- End-to-end examples for specs/behaviours/script-client.feature. The client object runs for real: JavaScript in node and
-- Lua in the plugin. The globals it keeps are real files that a later request reads back.
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: client script API", function()
  local server, scratch

  before_each(function()
    S.fresh {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/script-client.feature: client.log prints its text to Script Output and as a notice
  it("a JavaScript client.log of hello appears in Script Output and as a notice", function()
    server = S.start_server { ["GET /hello"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", '  client.log("hello");', "%}", "", "GET " .. server.url("/hello") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_truthy(S.last_response().script_pre_output:find("hello", 1, true))
    assert.is_true(S.has_message("hello"), S.messages())
  end)

  -- @scenario specs/behaviours/script-client.feature: Lua client.log prints inspected values, so a string is shown in quotes
  it("a Lua client.log of hello and 42 shows hello in quotes and 42 without quotes", function()
    server = S.start_server { ["GET /inspect"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        "  -- lua",
        '  client.log("hello")',
        "  client.log(42)",
        "%}",
        "",
        "GET " .. server.url("/inspect"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal('"hello"\n42\n', S.last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-client.feature: client.global.set keeps a value for later requests
  it("a value set by client.global.set in one request is read by the next request", function()
    server =
      S.start_server { ["POST /login"] = { status = 200, body = "{}" }, ["GET /next"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        '  client.global.set("token", "abc");',
        "%}",
        "POST " .. server.url("/login"),
        "",
        "###",
        "",
        "< {%",
        '  client.log(client.global.get("token"));',
        "%}",
        "GET " .. server.url("/next"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)

    assert.is_truthy(S.last_response().script_pre_output:find("abc", 1, true))
  end)

  -- @scenario specs/behaviours/script-client.feature: client.global clear, clearAll and isEmpty manage globals in JavaScript
  it("client.global.clear and clearAll leave isEmpty false, then true", function()
    server = S.start_server { ["GET /globals"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        '  client.global.set("a", "1");',
        '  client.global.set("b", "2");',
        '  client.global.clear("a");',
        "  client.log(client.global.isEmpty());",
        "  client.global.clearAll();",
        "  client.log(client.global.isEmpty());",
        "%}",
        "",
        "GET " .. server.url("/globals"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal("false\ntrue\n", S.last_response().script_pre_output)
  end)

  local clear_rows = {
    {
      cleared = '"a"',
      call = function()
        kulala.scripts_clear_global("a")
      end,
      left = "b,c",
    },
    {
      cleared = '"a" and "b"',
      call = function()
        kulala.scripts_clear_global { "a", "b" }
      end,
      left = "c",
    },
    {
      cleared = "every global",
      call = function()
        kulala.scripts_clear_global()
      end,
      left = "none",
    },
  }
  for _, row in ipairs(clear_rows) do
    -- @scenario specs/behaviours/script-client.feature: Clearing globals removes exactly the globals the caller names
    it("clearing " .. row.cleared .. " leaves the globals still set as " .. row.left, function()
      server = S.start_server { ["GET /globals"] = { status = 200, body = "{}" } }
      scratch = S.open_scratch({
        ["api/set.http"] = {
          "< {%",
          '  client.global.set("a", "1");',
          '  client.global.set("b", "2");',
          '  client.global.set("c", "3");',
          "%}",
          "GET " .. server.url("/globals"),
        },
        ["api/read.http"] = {
          "< {%",
          '  client.log(["a", "b", "c"].filter((k) => client.global.get(k) !== undefined).join(",") || "none");',
          "%}",
          "GET " .. server.url("/globals"),
        },
      }, "api/set.http")

      kulala.run()
      S.wait_settled(1)
      row.call()
      vim.cmd.edit(vim.fn.fnameescape(scratch .. "/api/read.http"))
      kulala.run()
      S.wait_settled(2)

      assert.are.equal(row.left .. "\n", S.last_response().script_pre_output)
    end)
  end

  -- @scenario specs/behaviours/script-client.feature: client.exit ends the rest of a JavaScript script at once
  it("client.exit ends the rest of a JavaScript script, so after is not printed", function()
    server = S.start_server { ["GET /exit"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        '  client.log("before");',
        "  client.exit();",
        '  client.log("after");',
        "%}",
        "",
        "GET " .. server.url("/exit"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local output = S.last_response().script_pre_output
    assert.is_truthy(output:find("before", 1, true), output)
    assert.is_nil(output:find("after", 1, true), output)
  end)

  -- @scenario specs/behaviours/script-client.feature: client.responses by name gives the newest response saved under that name
  it("client.responses by name gives the newest response saved under that name", function()
    server = S.start_server {
      ["POST /login"] = { { status = 200, body = "{}" }, { status = 201, body = "{}" } },
      ["GET /check"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "# @name login",
        "POST " .. server.url("/login"),
        "",
        "###",
        "",
        "# @name login",
        "POST " .. server.url("/login"),
        "",
        "###",
        "",
        "< {%",
        "  -- lua",
        '  client.log(client.responses["login"].response_code)',
        "%}",
        "GET " .. server.url("/check"),
      },
    }, "api/request.http")

    kulala.run_all()
    S.wait_settled(3)

    assert.are.equal("201\n", S.last_response().script_pre_output)
  end)

  -- @scenario specs/behaviours/script-client.feature: A Lua script reading a response name that was never sent gets nil
  it("a Lua script reading a response name that was never sent gets nil", function()
    server = S.start_server { ["GET /check"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = {
        "< {%",
        "  -- lua",
        '  client.log(client.responses["missing"])',
        "%}",
        "",
        "GET " .. server.url("/check"),
      },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal("nil\n", S.last_response().script_pre_output)
  end)
end)
