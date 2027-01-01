-- Integration binding for specs/behaviours/script-request.feature (SCRIPT-17 to SCRIPT-31).
-- Real temp files, real buffers and the real Node process that runs the bundled request object (engines/javascript).
-- The curl command is the stubbed one, so nothing reaches the network.
local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local kulala = require("kulala")

local h = require("test_helper")
local percent_decode = require("kulala.utils.uri").decode

local function new_dir(name)
  local dir = vim.fn.tempname() .. "-" .. name
  vim.fn.mkdir(dir .. "/api", "p")
  return dir
end

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

-- Every line the plugin printed, split and trimmed, in order.
local function printed(output)
  local lines = {}
  for _, entry in ipairs(output.log) do
    for _, line in ipairs(vim.split(vim.trim(entry), "\n", { plain = true })) do
      table.insert(lines, vim.trim(line))
    end
  end
  return lines
end

local function has_line(lines, text)
  return vim.tbl_contains(lines, text)
end

-- The path that curl uploads with --data-binary (the value after the flag), without its @.
local function upload_path(cmd)
  for i, arg in ipairs(cmd) do
    if arg == "--data-binary" then return cmd[i + 1]:sub(2) end
  end
end

describe("request object in pre-request and post-request scripts, integration", function()
  local curl, system, output, dir, saved_options, sent

  local function request_buf(lines)
    local path = dir .. "/api/test.http"
    write_lines(path, lines)
    h.create_buf(lines, path)
  end

  -- Runs the document as run-all does, then waits until the queue has finished every request it started.
  local function run_and_wait()
    DB.set_current_buffer()
    kulala.run_all()
    vim.wait(8000, function()
      return CMD.queue.total > 0 and CMD.queue.done >= CMD.queue.total
    end, 10)
    vim.wait(50)
  end

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    sent = {}
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        table.insert(sent, sys.args.cmd)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
    DB.global_data.responses = {}
    dir = new_dir("script-request")
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.g.kulala_selected_env = nil
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/script-request.feature: request.skip cancels the request before it is sent
  it("sends no request and shows no response when a pre-request script calls request.skip", function()
    request_buf {
      "< {%",
      "  request.skip();",
      "%}",
      "GET http://localhost:3001/skipped",
    }

    run_and_wait()

    assert.equal(0, curl.requests_no)
    assert.equal(0, #DB.global_data.responses)
  end)

  -- @scenario specs/behaviours/script-request.feature: request.replay sends the same request again
  it("sends the same request twice when the first post-request run calls request.replay", function()
    request_buf {
      "GET http://localhost:3001/same",
      "",
      "> {%",
      "  if (request.iteration() === 1) { request.replay(); }",
      "%}",
    }

    run_and_wait()

    assert.same({ "http://localhost:3001/same", "http://localhost:3001/same" }, curl.requests)
  end)

  -- @scenario specs/behaviours/script-request.feature: request.iteration gives the replay count starting at 1
  it("logs the iteration as 1 and then 2 after the replay", function()
    request_buf {
      "GET http://localhost:3001/count",
      "",
      "> {%",
      "  client.log(request.iteration());",
      "  if (request.iteration() === 1) { request.replay(); }",
      "%}",
    }

    run_and_wait()

    local counts = vim
      .iter(printed(output))
      ---@param line string
      :filter(function(line)
        return line:match("^%d+$") ~= nil
      end)
      :totable()
    assert.same({ "1", "2" }, counts)
  end)

  -- @scenario specs/behaviours/script-request.feature: A request variable set by one request is not visible to the next request
  it("keeps the {{id}} of the next request unchanged after the previous request set id", function()
    request_buf {
      "< {%",
      '  request.variables.set("id", "7");',
      "%}",
      "GET http://localhost:3001/items/1",
      "",
      "###",
      "",
      "GET http://localhost:3001/items/{{id}}",
    }

    run_and_wait()

    assert.equal(2, curl.requests_no)
    assert.equal("http://localhost:3001/items/{{id}}", percent_decode(curl.requests[2]))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.variables get and set accept dotted paths in JavaScript
  it("logs 5 for the dotted path user.id that the script set", function()
    request_buf {
      "< {%",
      '  request.variables.set("user.id", 5);',
      '  client.log(request.variables.get("user.id"));',
      "%}",
      "GET http://localhost:3001/users",
    }

    run_and_wait()

    assert.is_true(has_line(printed(output), "5"))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.environment.get returns the variable value or null
  it("logs the environment value of base_url, then null for a name the environment lacks", function()
    write_lines(dir .. "/http-client.env.json", { vim.json.encode { dev = { base_url = "https://api.example.test" } } })
    vim.g.kulala_selected_env = "dev"
    request_buf {
      "< {%",
      '  client.log(request.environment.get("base_url"));',
      '  client.log(request.environment.get("missing"));',
      "%}",
      "GET http://localhost:3001/users",
    }

    run_and_wait()

    local lines = printed(output)
    assert.is_true(has_line(lines, "https://api.example.test"))
    assert.is_true(has_line(lines, "null"))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.body.getRaw returns the body with its {{names}} left in place
  it("logs the body with {{userId}} left in place", function()
    request_buf {
      "< {%",
      "  client.log(request.body.getRaw());",
      "%}",
      "POST http://localhost:3001/users",
      "Content-Type: application/json",
      "",
      '{"id": "{{userId}}"}',
    }

    run_and_wait()

    assert.is_true(has_line(printed(output), '{"id": "{{userId}}"}'))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.body.tryGetSubstituted fills in the variable values
  it("logs the body with 42 in place of {{userId}}", function()
    request_buf {
      "@userId = 42",
      "",
      "< {%",
      "  client.log(request.body.tryGetSubstituted());",
      "%}",
      "POST http://localhost:3001/users",
      "Content-Type: application/json",
      "",
      '{"id": "{{userId}}"}',
    }

    run_and_wait()

    assert.is_true(has_line(printed(output), '{"id": "42"}'))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.body.getComputed returns the body exactly as curl sends it
  it("logs the computed body, identical to the body file that curl uploads", function()
    request_buf {
      "@userId = 42",
      "",
      "< {%",
      "  client.log(request.body.getComputed());",
      "%}",
      "POST http://localhost:3001/users",
      "Content-Type: application/json",
      "",
      '{"id": "{{userId}}"}',
    }

    run_and_wait()

    local path = upload_path(sent[1] or {})
    assert.is_truthy(path)
    local body = table.concat(vim.fn.readfile(path), "\n")
    assert.equal('{"id": "42"}', body)
    assert.is_true(has_line(printed(output), body))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.headers findByName and all return header names and values
  it("finds X-Id with value 9 by name and lists Accept with its value", function()
    request_buf {
      "< {%",
      '  const found = request.headers.findByName("X-Id");',
      '  client.log(found.name() + " " + found.tryGetSubstituted());',
      "  for (const item of request.headers.all()) {",
      '    client.log(item.name() + " " + item.tryGetSubstituted());',
      "  }",
      "%}",
      "GET http://localhost:3001/users",
      "Accept: application/json",
      "X-Id: 9",
    }

    run_and_wait()

    local lines = printed(output)
    assert.is_true(has_line(lines, "X-Id 9"))
    assert.is_true(has_line(lines, "Accept application/json"))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.url shows the URL before and after its variables are filled in
  it("logs the raw URL with {{base}} and {{id}}, then the URL with both filled in", function()
    request_buf {
      "@base = https://api.example.test",
      "@id = 7",
      "",
      "< {%",
      "  client.log(request.url.getRaw());",
      "  client.log(request.url.tryGetSubstituted());",
      "%}",
      "GET {{base}}/users/{{id}}",
    }

    run_and_wait()

    local lines = printed(output)
    assert.is_true(has_line(lines, "{{base}}/users/{{id}}"))
    assert.is_true(has_line(lines, "https://api.example.test/users/7"))
  end)

  -- @scenario specs/behaviours/script-request.feature: request.method() returns the HTTP method of the request
  it("logs POST for request.method()", function()
    request_buf {
      "< {%",
      "  client.log(request.method());",
      "%}",
      "POST http://localhost:3001/users",
    }

    run_and_wait()

    assert.is_true(has_line(printed(output), "POST"))
  end)

  -- @scenario specs/behaviours/script-request.feature: Lua edits to the raw URL, body and headers change what is sent
  it("sends the header that a Lua pre-request script wrote to request.headers_raw", function()
    request_buf {
      "< {%",
      "  -- lua",
      '  request.headers_raw["X-Mode"] = "edited"',
      "%}",
      "POST http://localhost:3001/v1/users",
      "X-Mode: original",
      "Content-Type: application/json",
      "",
      '{"id": 1}',
    }

    run_and_wait()

    local cmd = sent[1]
    assert.is_truthy(cmd)
    assert.is_true(vim.tbl_contains(cmd, "X-Mode:edited"))
    assert.is_false(vim.tbl_contains(cmd, "X-Mode:original"))
  end)

  -- @scenario specs/behaviours/script-request.feature: Lua edits to the raw URL, body and headers change what is sent
  it("sends the edited URL, body and header that a Lua pre-request script wrote", function()
    request_buf {
      "< {%",
      "  -- lua",
      '  request.url_raw = "https://api.example.test/v2/users"',
      '  request.body_raw = "{}"',
      '  request.headers["X-Mode"] = "edited"',
      "%}",
      "POST http://localhost:3001/v1/users",
      "X-Mode: original",
      "Content-Type: application/json",
      "",
      '{"id": 1}',
    }

    run_and_wait()

    local cmd = sent[1]
    assert.is_truthy(cmd)
    assert.equal("https://api.example.test/v2/users", cmd[#cmd])
    assert.equal("{}", table.concat(vim.fn.readfile(upload_path(cmd)), "\n"))
    assert.is_true(vim.tbl_contains(cmd, "X-Mode:edited"))
  end)

  -- @scenario specs/behaviours/script-request.feature: A skip in a post-request script does not stop the request from being sent
  it("sends the request and records its response when a post-request script calls request.skip", function()
    request_buf {
      "GET http://localhost:3001/users",
      "",
      "> {%",
      "  request.skip();",
      "%}",
    }

    run_and_wait()

    assert.equal(1, curl.requests_no)
    assert.equal(1, #DB.global_data.responses)
  end)

  -- @scenario specs/behaviours/script-request.feature: A skipped request logs a warning that names the line where the request starts
  it("warns that the skipped request at line 4 is skipped", function()
    request_buf {
      "GET http://localhost:3001/first",
      "",
      "###",
      "< {%",
      "  request.skip();",
      "%}",
      "GET http://localhost:3001/second",
    }

    run_and_wait()

    assert.is_true(has_line(printed(output), "Request at line: 4 is skipped"))
  end)
end)
