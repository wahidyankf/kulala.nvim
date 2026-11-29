-- Plain unit spec for kulala.parser.scripts.lua (coverage batch c): the assertion helpers, the client and request
-- helpers that a Lua script can call, and the files the run writes. The file system is the doubled in-memory one.
local D = require("unit.behaviours.doubles")
local Fs = require("kulala.utils.fs")
local Globals = require("kulala.globals")
local Logger = require("kulala.logger")
local LuaScripts = require("kulala.parser.scripts.lua")

local REQUEST_VARIABLES = "/unit/request_variables.json"
local GLOBAL_VARIABLES = "/unit/global_variables.json"

local function run(phase, lines, request, response)
  local scripts = { inline = lines, files = {}, priority = "inline" }
  return LuaScripts.run(phase, scripts, request or {}, response)
end

local function recorded_asserts()
  return vim.json.decode(D.files[Globals.ASSERT_OUTPUT_FILE]).results
end

describe("kulala.parser.scripts.lua assertions", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    stub(Fs, "get_request_scripts_variables_file_path", function()
      return REQUEST_VARIABLES
    end)
    stub(Fs, "get_global_scripts_variables_file_path", function()
      return GLOBAL_VARIABLES
    end)
    D.install()
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  it("records each assertion helper with its suite, message and outcome", function()
    local status = run("post_request", {
      'client.test("suite", function()',
      '  client.assert.is_true(true, "true")',
      '  client.assert.is_false(true, "false")',
      '  client.assert.same(1, 2, "same")',
      '  client.assert.response_has("a.b", 5, "response")',
      '  client.assert.headers_has("content-type", "json", "header")',
      '  client.assert.body_has("text", "body")',
      '  client.assert.json_has("items.2.id", 7, "json")',
      "end)",
    }, {}, {
      json = { a = { b = 5 }, items = { { id = 3 }, { id = 7 } } },
      body = "body text",
      headers_tbl = { ["content-type"] = "json" },
    })

    local results = recorded_asserts()
    assert.is_true(status)
    assert.equal(7, #results)
    assert.equal('true: expected: "true", got: "true"', results[1].message)
    assert.is_true(results[1].status)
    assert.equal('false: expected: "false", got: "true"', results[2].message)
    assert.is_false(results[2].status)
    assert.equal('same: expected: "2", got: "1"', results[3].message)
    assert.is_false(results[3].status)
    assert.equal('response: expected: "5", got: "5"', results[4].message)
    assert.is_true(results[4].status)
    assert.equal('header: expected: "json", got: "json"', results[5].message)
    assert.is_true(results[5].status)
    assert.equal('json: expected: "7", got: "7"', results[7].message)
    assert.is_true(results[7].status)
    -- has_string records the position it found, not a boolean, so only its truth is checked
    assert.equal('body: expected: "text", got: "body text"', results[6].message)
    assert.truthy(results[6].status)
  end)

  it("shortens a long value to fifty characters in a string assertion", function()
    run("post_request", {
      'client.assert.has_string(string.rep("x", 60), "y", "long")',
    })

    local results = recorded_asserts()
    assert.equal('long: expected: "y", got: "' .. string.rep("x", 50) .. '..."', results[1].message)
    assert.is_nil(results[1].status)
  end)

  it("records a body string that is found as passing", function()
    run("post_request", {
      'client.assert.body_has("world", "body")',
    }, {}, { body = "hello world" })

    local results = recorded_asserts()
    assert.truthy(results[1].status)
    assert.equal('body: expected: "world", got: "hello world"', results[1].message)
  end)
end)

describe("kulala.parser.scripts.lua client and request helpers", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    stub(Fs, "get_request_scripts_variables_file_path", function()
      return REQUEST_VARIABLES
    end)
    stub(Fs, "get_global_scripts_variables_file_path", function()
      return GLOBAL_VARIABLES
    end)
    D.install()
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  it("clears the global variables that the script can read", function()
    D.files[GLOBAL_VARIABLES] = '{"token":"t","other":"o"}'

    run("post_request", {
      'client.assert.same(client.global.token, "t", "before")',
      "client.clear_all()",
    })

    assert.same({}, vim.json.decode(D.files[GLOBAL_VARIABLES]))
    assert.truthy(recorded_asserts()[1].status)
  end)

  it("reads a request environment value that the request does not hold itself", function()
    run("pre_request", {
      'client.assert.same(request.environment.host, "h", "fallback")',
      'client.assert.same(request.environment().host, "h", "merged")',
    }, { environment = { host = "h" } })

    local results = recorded_asserts()
    assert.truthy(results[1].status)
    assert.truthy(results[2].status)
  end)

  it("stores the skip flag in the request variables", function()
    run("pre_request", { "request.skip()" })

    local stored = vim.json.decode(D.files[REQUEST_VARIABLES])
    assert.equal("true", stored.__skip_request)
  end)

  it("stores the replay flag in the request variables", function()
    run("post_request", { "request.replay()" })

    local stored = vim.json.decode(D.files[REQUEST_VARIABLES])
    assert.equal("true", stored.__replay_request)
  end)

  it("answers the iteration number that the request variables hold", function()
    D.files[REQUEST_VARIABLES] = '{"__iteration":"3"}'

    run("pre_request", { 'client.assert.same(request.iteration(), "3", "iteration")' })

    assert.truthy(recorded_asserts()[1].status)
  end)

  it("reports a script that raises an error and returns false", function()
    local errors = {}
    stub(Logger, "error", function(message)
      table.insert(errors, message)
    end)

    assert.is_false(run("post_request", { 'error("boom")' }))
    assert.equal(1, #errors)
    assert.truthy(errors[1]:find("Error executing inline script", 1, true))
  end)

  it("answers nil for a response that no earlier request stored, so a script can test for it", function()
    local status = run("post_request", {
      'client.test("suite", function()',
      '  client.assert.is_true(client.responses.missing == nil, "no such response")',
      "end)",
    }, {}, {})

    local results = recorded_asserts()
    assert.is_true(status)
    assert.is_true(results[1].status)
  end)
end)
