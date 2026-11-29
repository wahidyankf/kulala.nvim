-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Oauth = require("kulala.cmd.oauth")

local UUID = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"

local function logged(fragment)
  for _, message in ipairs(D.messages) do
    if message:find(fragment, 1, true) then return true end
  end
  return false
end

describe("HTTP dynamic variables", function()
  before_each(function()
    D.install()
  end)

  after_each(function()
    D.reset()
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The uuid variable gives a new UUID-style value on each use
  it("gives a new UUID-style value on each use", function()
    local ids = {}
    for i = 1, 2 do
      local res = D.run { "POST https://example.com/ids", "", '{"id": "{{$uuid}}"}' }
      ids[i] = vim.json.decode(D.body_of(res.sent[#res.sent])).id
    end

    assert.are_not.same(ids[1], ids[2])
    assert.is_truthy(ids[1]:match(UUID))
    assert.is_truthy(ids[2]:match(UUID))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: An unknown dynamic variable warns and a plain custom value logs an error
  it("warns about an unknown dynamic variable", function()
    D.run { "POST https://example.com/unknown", "", "{{$noSuchName}}" }

    assert.is_true(logged("The dynamic variable '$noSuchName' was not found"))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: An unknown dynamic variable warns and a plain custom value logs an error
  it("logs an error when a custom dynamic variable is not a function", function()
    Config.get().custom_dynamic_variables = { ["$badValue"] = "text" }

    D.run { "POST https://example.com/bad", "", "{{$badValue}}" }

    assert.is_true(logged("Custom dynamic variable $badValue must be a function"))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The timestamp variable gives the current Unix time in seconds
  it("sends the Unix time in seconds from the clock", function()
    local res = D.run { "POST https://example.com/time", "Content-Type: text/plain", "", "{{$timestamp}}" }

    assert.are.equal(tostring(D.now), D.body_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The date variable gives the local date as yyyy-mm-dd
  it("sends the local date in yyyy-mm-dd form", function()
    local res = D.run { "POST https://example.com/date", "Content-Type: text/plain", "", "{{$date}}" }

    assert.is_truthy(D.body_of(res.sent[1]):match("^%d%d%d%d%-%d%d%-%d%d$"))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The randomInt variable gives a whole number from 0 to 9999999
  it("sends a whole number drawn from 0 to 9999999", function()
    local res = D.run { "POST https://example.com/random", "Content-Type: text/plain", "", "{{$randomInt}}" }

    local body = D.body_of(res.sent[1])
    local value = tonumber(body)
    assert.is_truthy(body:match("^%d+$"))
    assert.is_true(value >= 0 and value <= 9999999)
    assert.is_true(vim.iter(D.random_calls):any(function(call)
      return call[1] == 0 and call[2] == 9999999
    end))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The isoTimestamp variable gives the UTC time in ISO 8601 form
  it("sends the UTC time in ISO 8601 form", function()
    local res = D.run { "POST https://example.com/iso", "Content-Type: text/plain", "", "{{$isoTimestamp}}" }

    assert.are.equal("2023-11-14T22:13:20Z", D.body_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: A custom dynamic variable function fills its matching name
  it("sends the value of the custom function that matches the name", function()
    Config.get().custom_dynamic_variables = {
      ["$greeting"] = function()
        return "hello"
      end,
    }

    local res = D.run { "POST https://example.com/hello", "Content-Type: text/plain", "", "{{$greeting}}" }

    assert.are.same("hello", D.body_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The auth token variable inserts the OAuth access token of a named config
  it("sends the access token of the named OAuth config", function()
    local snapshot = assert:snapshot()
    stub(Oauth, "get_token", function(kind, config_id)
      if kind == "token" and config_id == "github" then return "tok-123" end
    end)

    local res = D.run { "POST https://example.com/token", "Content-Type: text/plain", "", "{{$auth.token('github')}}" }

    snapshot:revert()
    assert.are.same("tok-123", D.body_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The auth idToken variable inserts the OAuth id token of a named config
  it("sends the id token of the named OAuth config", function()
    local snapshot = assert:snapshot()
    stub(Oauth, "get_token", function(kind, config_id)
      if kind == "idToken" and config_id == "github" then return "id-456" end
    end)

    local res = D.run { "POST https://example.com/id", "Content-Type: text/plain", "", "{{$auth.idToken('github')}}" }

    snapshot:revert()
    assert.are.same("id-456", D.body_of(res.sent[1]))
  end)
end)
