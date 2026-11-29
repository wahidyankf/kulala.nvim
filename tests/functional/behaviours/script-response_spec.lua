---@diagnostic disable: undefined-field, redefined-local
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local kulala = require("kulala")

local h = require("test_helper")

-- Real temp files and real script processes: node runs the pre-request and post-request scripts, and the curl command
-- is the stubbed one that answers with the response each scenario names.
local URL = "http://localhost:3001/status"

local function last_response()
  return DB.global_data.responses[#DB.global_data.responses]
end

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

-- The output of a script run, trimmed.
local function output_of(kind, response)
  local text = kind == "pre" and response.script_pre_output or response.script_post_output
  return vim.trim(text)
end

describe("script response object, integration", function()
  local curl, system, output, dir, saved_options

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub {}
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
    DB.global_data.responses = {}
    dir = vim.fn.tempname() .. "-script-response"
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.fn.delete(dir, "rf")
  end)

  -- The server answers the request with these status line, headers, body and status code.
  local function serve(headers, body, status)
    curl.stub {
      [URL] = {
        headers = headers,
        body = body,
        stats = ('{ "response_code": %d }'):format(status or 200),
      },
    }
  end

  -- Writes the request file and opens it, so the script runs in the request folder.
  local function request_buf(lines)
    local path = dir .. "/api/test.http"
    write_lines(path, lines)
    h.create_buf(lines, path)
  end

  local function run_and_wait()
    DB.set_current_buffer()
    kulala.run()
    vim.wait(5000, function()
      return #DB.global_data.responses >= 1 and curl.requests_no >= 1
    end, 10)
    return last_response()
  end

  -- A request with a post-request script made of the given JavaScript lines.
  local function post_script(script_lines)
    local lines = { "GET " .. URL, "", "> {%" }
    vim.list_extend(lines, script_lines)
    vim.list_extend(lines, { "%}" })
    request_buf(lines)
    return run_and_wait()
  end

  -- @scenario specs/behaviours/script-response.feature: response.responseCode and response.status both give the HTTP status code
  it("the post-request script logs 201 twice for a 201 response", function()
    serve("HTTP/1.1 201 Created\nContent-Type: application/json\n\n", '{"ok":true}', 201)

    local response = post_script { "  client.log(response.responseCode);", "  client.log(response.status);" }

    assert.equal("201\n201", output_of("post", response))
  end)

  -- @scenario specs/behaviours/script-response.feature: response.body is a parsed object for JSON and the raw text otherwise
  it("the post-request script logs the name from a JSON body", function()
    serve("HTTP/1.1 200 OK\n\n", '{"name":"Ada"}')

    local response = post_script { "  client.log(response.body.name);" }

    assert.equal("Ada", output_of("post", response))
  end)

  -- @scenario specs/behaviours/script-response.feature: response.body is a parsed object for JSON and the raw text otherwise
  it("the post-request script logs the raw text of a body that is not JSON", function()
    serve("HTTP/1.1 200 OK\n\n", "hello")

    local response = post_script { "  client.log(response.body);" }

    assert.equal("hello", output_of("post", response))
  end)

  -- @scenario specs/behaviours/script-response.feature: response.headers.valueOf returns the first value or null
  it("the post-request script logs 5 for X-Rate and null for a missing header", function()
    serve("HTTP/1.1 200 OK\nX-Rate: 5\n\n", "{}")

    local response = post_script {
      '  client.log(response.headers.valueOf("X-Rate"));',
      '  client.log(response.headers.valueOf("X-Missing"));',
    }

    assert.equal("5\nnull", output_of("post", response))
  end)

  -- @scenario specs/behaviours/script-response.feature: response.headers.valuesOf returns every value of a repeated header
  it("the post-request script logs both Set-Cookie values of a repeated header", function()
    serve("HTTP/1.1 200 OK\nSet-Cookie: a=1\nSet-Cookie: b=2\n\n", "{}")

    local response = post_script { '  client.log(response.headers.valuesOf("Set-Cookie").value.join(" "));' }

    assert.equal("a=1 b=2", output_of("post", response))
  end)

  -- @scenario specs/behaviours/script-response.feature: Header lookups in scripts are case-sensitive
  it("a lookup of content-type gives null while Content-Type gives the value", function()
    serve("HTTP/1.1 200 OK\nContent-Type: application/json\n\n", "{}")

    local response = post_script {
      '  client.log(response.headers.valueOf("content-type"));',
      '  client.log(response.headers.valueOf("Content-Type"));',
    }

    assert.equal("null\napplication/json", output_of("post", response))
  end)

  -- @scenario specs/behaviours/script-response.feature: A pre-request JavaScript script has no response or assert objects
  it("a pre-request JavaScript script logs undefined for response and assert", function()
    request_buf {
      "< {%",
      "  client.log(typeof response);",
      "  client.log(typeof assert);",
      "%}",
      "",
      "GET " .. URL,
    }
    serve("HTTP/1.1 200 OK\n\n", "{}")

    local response = run_and_wait()

    assert.equal("undefined\nundefined", output_of("pre", response))
  end)
end)
