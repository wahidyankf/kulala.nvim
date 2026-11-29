-- End-to-end examples for specs/behaviours/script-errors.feature. A script that fails is reported by the plugin, and the
-- request it belongs to still reaches the real loopback server.
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: script errors and unreadable script files", function()
  local server, scratch

  before_each(function()
    S.fresh {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/script-errors.feature: A Lua load or run error is shown as an error notice
  it("a Lua pre-request script with a syntax error shows an error notice that describes the Lua error", function()
    server = S.start_server { ["GET /lua"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", "  -- lua", "  client.log(", "%}", "", "GET " .. server.url("/lua") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local messages = S.messages()
    assert.is_truthy(messages:find("Error loading inline script", 1, true), messages)
  end)

  -- @scenario specs/behaviours/script-errors.feature: JavaScript error output is shown as an error and in Script Output
  it("a JavaScript error with the text bad input shows an error notice and bad input in Script Output", function()
    S.fresh { debug = 4 }
    server = S.start_server { ["GET /throw"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", '  throw new Error("bad input");', "%}", "", "GET " .. server.url("/throw") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_true(S.has_message("Errors while running JS script"), S.messages())
    assert.is_truthy(S.last_response().script_pre_output:find("bad input", 1, true))
  end)

  -- @scenario specs/behaviours/script-errors.feature: An unreadable script file logs an error and the request still runs
  it("a script file that cannot be read logs an error and the server still receives the request", function()
    server = S.start_server { ["GET /unreadable"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< ./missing.js", "", "GET " .. server.url("/unreadable") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_true(S.has_message("Could not read the pre_request script"), S.messages())
    assert.are.equal(1, #server.requests)
  end)

  -- @scenario specs/behaviours/script-errors.feature: A script error alone does not stop or fail a request
  it("a pre-request JavaScript script that throws does not stop the request or mark it failed", function()
    server = S.start_server { ["GET /ok"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/request.http"] = { "< {%", '  throw new Error("script failed");', "%}", "", "GET " .. server.url("/ok") },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.are.equal(1, #server.requests)
    assert.is_true(S.last_response().status)
  end)
end)
