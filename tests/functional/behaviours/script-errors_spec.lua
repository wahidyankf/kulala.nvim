---@diagnostic disable: undefined-field, redefined-local
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local kulala = require("kulala")

local h = require("test_helper")

-- Real temp files and real script processes: node runs the request scripts, and the curl command is the stubbed one.
local function last_response()
  return DB.global_data.responses[#DB.global_data.responses]
end

local function new_dir(name)
  local dir = vim.fn.tempname() .. "-" .. name
  vim.fn.mkdir(dir .. "/api", "p")
  return dir
end

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

describe("script errors, integration", function()
  local curl, system, output, dir, saved_options

  -- The request file must exist on disk, or the plugin takes the working directory as the request folder.
  local function request_buf(lines, path)
    write_lines(path, lines)
    h.create_buf(lines, path)
  end

  local function run_and_wait(n)
    DB.set_current_buffer()
    kulala.run()
    vim.wait(5000, function()
      return #DB.global_data.responses >= n and curl.requests_no >= n
    end, 10)
  end

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
    DB.global_data.responses = {}
    dir = new_dir("script-errors")
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.fn.delete(dir, "rf")
  end)

  local function printed(fragment)
    return vim.iter(output.log):any(function(line)
      return tostring(line):find(fragment, 1, true) ~= nil
    end)
  end

  -- @scenario specs/behaviours/script-errors.feature: A Lua load or run error is shown as an error notice
  it("a Lua pre-request script with a syntax error is shown as an error notice", function()
    request_buf({
      "< {%",
      "  -- lua",
      "  client.log(",
      "%}",
      "",
      "GET http://localhost:3001/broken",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_true(printed("Error loading inline script"))
  end)

  -- @scenario specs/behaviours/script-errors.feature: JavaScript error output is shown as an error and in Script Output
  it("JavaScript error output is shown as an error notice and in Script Output", function()
    request_buf({
      "< {%",
      '  throw new Error("bad input");',
      "%}",
      "",
      "GET http://localhost:3001/bad",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_true(printed("Errors while running JS script"))
    assert.is_truthy(last_response().script_pre_output:find("bad input", 1, true))
  end)

  -- @scenario specs/behaviours/script-errors.feature: An unreadable script file logs an error and the request still runs
  it("an unreadable script file logs an error and the server still receives the request", function()
    request_buf({
      "< ./does-not-exist.lua",
      "",
      "GET http://localhost:3001/still-sent",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.is_true(printed("Error reading script file"))
    assert.equal(1, curl.requests_no)
    assert.equal("http://localhost:3001/still-sent", curl.requests[1])
  end)

  -- @scenario specs/behaviours/script-errors.feature: A script error alone does not stop or fail a request
  it("a JavaScript pre-request script that throws does not stop the request or mark it failed", function()
    request_buf({
      "< {%",
      '  throw new Error("boom");',
      "%}",
      "",
      "GET http://localhost:3001/after-error",
    }, dir .. "/api/test.http")

    run_and_wait(1)

    assert.equal(1, curl.requests_no)
    assert.equal("http://localhost:3001/after-error", curl.requests[1])
    assert.is_true(last_response().status)
  end)
end)
