-- End-to-end examples for dynamic variables. Each test sends a request whose body holds a {{$name}} variable, so the value
-- the loopback server receives is the value the real curl sent.
local DB = require("kulala.db")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP dynamic variables", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    helper.restore_log()
    server, scratch = nil, nil
  end)

  ---Runs the file's request once and waits until its response is shown.
  local function send()
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for_response(before)
  end

  ---Starts a server that answers every request in the file, and opens a POST with the body.
  local function post_with_body(body)
    server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file {
      "POST " .. server.url("/echo"),
      "",
      body,
    }
  end

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The uuid variable gives a new UUID-style value on each use
  it("sends a new UUID-style value on each use", function()
    server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file {
      "POST " .. server.url("/echo"),
      "Content-Type: application/json",
      "",
      '{"id": "{{$uuid}}"}',
    }
    send()
    send()

    assert.are.equal(2, #server.requests)
    local first = vim.json.decode(server.requests[1].body).id
    local second = vim.json.decode(server.requests[2].body).id
    local uuid = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"
    assert.is_not_nil(first:match(uuid), "first id was " .. first)
    assert.is_not_nil(second:match(uuid), "second id was " .. second)
    assert.are_not.equal(first, second)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The timestamp variable gives the current Unix time in seconds
  it("sends the current Unix time in seconds", function()
    post_with_body("{{$timestamp}}")
    local before = os.time()
    send()
    local after = os.time()

    local sent = server.requests[1].body
    assert.is_not_nil(sent:match("^%d+$"), "body was " .. sent)
    assert.is_true(tonumber(sent) >= before - 2 and tonumber(sent) <= after + 2, "body was " .. sent)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The date variable gives the local date as yyyy-mm-dd
  it("sends the local date as yyyy-mm-dd", function()
    post_with_body("{{$date}}")
    local before = os.date("%Y-%m-%d")
    send()
    local after = os.date("%Y-%m-%d")

    local sent = server.requests[1].body
    assert.is_not_nil(sent:match("^%d%d%d%d%-%d%d%-%d%d$"), "body was " .. sent)
    assert.is_true(sent == before or sent == after, "body was " .. sent)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The randomInt variable gives a whole number from 0 to 9999999
  it("sends a whole number from 0 to 9999999", function()
    post_with_body("{{$randomInt}}")
    send()

    local sent = server.requests[1].body
    assert.is_not_nil(sent:match("^%d+$"), "body was " .. sent)
    assert.is_true(tonumber(sent) >= 0 and tonumber(sent) <= 9999999, "body was " .. sent)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The isoTimestamp variable gives the UTC time in ISO 8601 form
  it("sends the current UTC time in ISO 8601 form", function()
    post_with_body("{{$isoTimestamp}}")
    local before = os.date("!%Y-%m-%dT%H:%M:%SZ")
    send()
    local after = os.date("!%Y-%m-%dT%H:%M:%SZ")

    local sent = server.requests[1].body
    assert.is_not_nil(sent:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$"), "body was " .. sent)
    assert.is_true(sent >= before and sent <= after, "body was " .. sent)
  end)

  -- The OAuth configuration lives in the private env file under Security.Auth, as the plugin stores it. Acquire
  -- Automatically is off, so the stored token is read and no token request leaves the machine.
  ---@param auth_data table
  local function write_oauth_config(auth_data)
    -- acquired_at and expires_in are what the OAuth flow stores beside a token; without them the token counts as expired
    local stored = vim.tbl_extend("force", auth_data, { acquired_at = os.time(), expires_in = 3600 })
    local private =
      { dev = { Security = { Auth = { github = { ["Acquire Automatically"] = false, auth_data = stored } } } } }
    vim.fn.writefile({ vim.json.encode(private) }, scratch .. "/http-client.private.env.json")
  end

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The auth token variable inserts the OAuth access token of a named config
  it("inserts the OAuth access token of the named config", function()
    post_with_body("{{$auth.token('github')}}")
    write_oauth_config { access_token = "tok-123" }
    send()

    assert.are.equal("tok-123", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The auth idToken variable inserts the OAuth id token of a named config
  it("inserts the OAuth id token of the named config", function()
    post_with_body("{{$auth.idToken('github')}}")
    write_oauth_config { id_token = "id-456" }
    send()

    assert.are.equal("id-456", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: A custom dynamic variable function fills its matching name
  it("fills a custom dynamic variable from its function", function()
    helper.fresh_state {
      custom_dynamic_variables = {
        ["$greeting"] = function()
          return "hello"
        end,
      },
    }
    post_with_body("{{$greeting}}")
    send()

    assert.are.equal("hello", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: An unknown dynamic variable warns and a plain custom value logs an error
  it("warns about an unknown dynamic variable", function()
    local notices = helper.record_log()
    post_with_body("{{$noSuchName}}")
    send()

    ---@param n kulala.test.Notice
    local warned = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.WARN and n.message:find("$noSuchName", 1, true) ~= nil
    end)
    assert.is_not_nil(warned, "no warning names $noSuchName")
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: An unknown dynamic variable warns and a plain custom value logs an error
  it("logs an error when a custom dynamic variable is a plain value", function()
    helper.fresh_state { custom_dynamic_variables = { ["$badValue"] = "text" } }
    local notices = helper.record_log()
    post_with_body("{{$badValue}}")
    send()

    ---@param n kulala.test.Notice
    local failed = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.ERROR and n.message:find("must be a function", 1, true) ~= nil
    end)
    assert.is_not_nil(failed, "no error says the value must be a function")
  end)
end)
