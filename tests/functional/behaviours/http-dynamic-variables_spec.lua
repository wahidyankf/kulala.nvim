-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
---@diagnostic disable: undefined-field
local CONFIG = require("kulala.config")
local h = require("test_helper")
local kulala = require("kulala")

-- Writes a document to a real file in a new temp directory and opens it, so the buffer has a real path.
local function open_document(lines)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/dynamic.http"
  vim.fn.writefile(lines, path)
  vim.cmd.edit(path)
  return dir
end

-- The body that a sent curl command uploads, read from its real body file.
local function uploaded_body(cmd)
  for i, arg in ipairs(cmd) do
    if arg == "--data-binary" then return table.concat(vim.fn.readfile(cmd[i + 1]:sub(2)), "\n") end
  end
end

-- An env file holding a GitHub OAuth config with an access token and an id token that have not expired.
local function oauth_env()
  return vim.json.encode {
    dev = {
      Security = {
        Auth = {
          github = {
            auth_data = {
              access_token = "tok-123",
              id_token = "id-456",
              acquired_at = os.time(),
              expires_in = 3600,
            },
          },
        },
      },
    },
  }
end

local UUID = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"

describe("HTTP dynamic variables (behaviours)", function()
  local curl, system, output, dir
  local sent

  before_each(function()
    h.delete_all_bufs()
    sent = {}

    output = h.Output.stub()
    curl = h.Curl.stub {}
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        table.insert(sent, vim.deepcopy(sys.args.cmd))
        curl.request(sys)
      end,
    })

    CONFIG.setup { debug = true }
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.setup {}
    vim.g.kulala_selected_env = nil
    if dir then vim.fn.delete(dir, "rf") end
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The uuid variable gives a new UUID-style value on each use
  it("sends a new UUID-style value on each use", function()
    dir = open_document { "POST https://example.com/ids", "", '{"id": "{{$uuid}}"}' }
    curl.stub { ["https://example.com/ids"] = { body = "{}" } }

    local ids = {}
    for run = 1, 2 do
      kulala.run()
      system:wait(3000, function()
        return curl.requests_no == run
      end)
      ids[run] = vim.json.decode(uploaded_body(sent[run])).id
    end

    assert.are_not.same(ids[1], ids[2])
    assert.is_truthy(ids[1]:match(UUID))
    assert.is_truthy(ids[2]:match(UUID))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: An unknown dynamic variable warns and a plain custom value logs an error
  it("warns about an unknown dynamic variable", function()
    dir = open_document { "POST https://example.com/unknown", "", "{{$noSuchName}}" }
    curl.stub { ["https://example.com/unknown"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    assert.has_string(output.log, "The dynamic variable '$noSuchName' was not found")
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: An unknown dynamic variable warns and a plain custom value logs an error
  it("logs an error when a custom dynamic variable is not a function", function()
    CONFIG.setup { debug = true, custom_dynamic_variables = { ["$badValue"] = "text" } }
    dir = open_document { "POST https://example.com/bad", "", "{{$badValue}}" }
    curl.stub { ["https://example.com/bad"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    assert.has_string(output.log, "Custom dynamic variable $badValue must be a function")
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The timestamp variable gives the current Unix time in seconds
  it("sends the Unix time in seconds, close to the clock", function()
    dir = open_document { "POST https://example.com/time", "Content-Type: text/plain", "", "{{$timestamp}}" }
    curl.stub { ["https://example.com/time"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    local body = uploaded_body(sent[1])
    assert.is_truthy(body:match("^%d+$"))
    assert.is_true(math.abs(tonumber(body) - os.time()) <= 5)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The date variable gives the local date as yyyy-mm-dd
  it("sends the local date in yyyy-mm-dd form", function()
    dir = open_document { "POST https://example.com/date", "Content-Type: text/plain", "", "{{$date}}" }
    curl.stub { ["https://example.com/date"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    assert.are.same(os.date("%Y-%m-%d"), uploaded_body(sent[1]))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The randomInt variable gives a whole number from 0 to 9999999
  it("sends a whole number from 0 to 9999999", function()
    dir = open_document { "POST https://example.com/random", "Content-Type: text/plain", "", "{{$randomInt}}" }
    curl.stub { ["https://example.com/random"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    local body = uploaded_body(sent[1])
    assert.is_truthy(body:match("^%d+$"))
    assert.is_true(tonumber(body) <= 9999999)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The isoTimestamp variable gives the UTC time in ISO 8601 form
  it("sends the current UTC time in ISO 8601 form", function()
    dir = open_document { "POST https://example.com/iso", "Content-Type: text/plain", "", "{{$isoTimestamp}}" }
    curl.stub { ["https://example.com/iso"] = { body = "{}" } }

    local before = os.date("!%Y-%m-%dT%H:%M:%SZ")
    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)
    local after = os.date("!%Y-%m-%dT%H:%M:%SZ")

    local body = uploaded_body(sent[1])
    assert.is_truthy(body:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$"))
    assert.is_true(body == before or body == after)
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: A custom dynamic variable function fills its matching name
  it("sends the value of the custom function that matches the name", function()
    CONFIG.setup {
      debug = true,
      custom_dynamic_variables = {
        ["$greeting"] = function()
          return "hello"
        end,
      },
    }
    dir = open_document { "POST https://example.com/hello", "Content-Type: text/plain", "", "{{$greeting}}" }
    curl.stub { ["https://example.com/hello"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    assert.are.same("hello", uploaded_body(sent[1]))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The auth token variable inserts the OAuth access token of a named config
  it("sends the access token of the named OAuth config from the env file", function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.fn.writefile({ oauth_env() }, dir .. "/http-client.env.json")
    vim.g.kulala_selected_env = "dev"
    local path = dir .. "/vars.http"
    vim.fn.writefile(
      { "POST https://example.com/token", "Content-Type: text/plain", "", "{{$auth.token('github')}}" },
      path
    )
    vim.cmd.edit(path)
    curl.stub { ["https://example.com/token"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    assert.are.same("tok-123", uploaded_body(sent[1]))
  end)

  -- @scenario specs/behaviours/http-dynamic-variables.feature: The auth idToken variable inserts the OAuth id token of a named config
  it("sends the id token of the named OAuth config from the env file", function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.fn.writefile({ oauth_env() }, dir .. "/http-client.env.json")
    vim.g.kulala_selected_env = "dev"
    local path = dir .. "/vars.http"
    vim.fn.writefile(
      { "POST https://example.com/id", "Content-Type: text/plain", "", "{{$auth.idToken('github')}}" },
      path
    )
    vim.cmd.edit(path)
    curl.stub { ["https://example.com/id"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    assert.are.same("id-456", uploaded_body(sent[1]))
  end)
end)
