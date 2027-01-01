-- Integration binding for proto-tool-availability.feature (contract C13). The tools are real: a missing path is really
-- missing, and a helper that must run is a real shell script in a temp folder. The messages are captured from the
-- output that the user sees. No network is used.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Graphql = require("kulala.graphql")
local HEALTH = require("kulala.health")
local kulala = require("kulala")

local h = require("test_helper")

-- Set per test to a path inside the temp folder that the test creates and removes; nothing is written at this path.
local MISSING

local function new_report()
  local report = { lines = {} }
  local function recorder(level)
    return function(message)
      table.insert(report.lines, { level = level, message = message })
    end
  end
  report.start, report.info, report.ok = recorder("start"), recorder("info"), recorder("ok")
  report.warn, report.error = recorder("warn"), recorder("error")
  return report
end

-- Writes an executable shell script at path, so the plugin can run it as a helper tool.
local function write_tool(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
  vim.fn.setfperm(path, "rwxr-xr-x")
  return path
end

describe("helper tools needed by requests, integration", function()
  local output, saved_options, dir

  before_each(function()
    h.delete_all_bufs()
    dir = vim.fn.tempname() .. "-tools"
    vim.fn.mkdir(dir .. "/api", "p")
    MISSING = dir .. "/no-such-helper-tool"
    output = h.Output.stub()
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
  end)

  after_each(function()
    h.delete_all_bufs()
    output.reset()
    CONFIG.options = saved_options
    DB.set_current_buffer()
    vim.fn.delete(dir, "rf")
  end)

  local function printed(fragment)
    return vim.iter(output.log):any(function(line)
      return tostring(line):find(fragment, 1, true) ~= nil
    end)
  end

  local function open_request(lines)
    local path = dir .. "/api/requests.http"
    vim.fn.writefile(lines, path)
    h.create_buf(lines, path)
    DB.set_current_buffer()
  end

  -- @scenario specs/behaviours/proto-tool-availability.feature: A missing helper tool stops the request with an error
  it("stops a request that needs curl, and shows an error, when curl is not installed", function()
    CONFIG.set { curl_path = MISSING }
    local responses = #DB.global_data.responses
    open_request { "GET https://api.example.com/status" }

    kulala.run()
    vim.wait(3000, function()
      return printed("is not found")
    end, 10)

    assert.is_true(printed("Executable " .. MISSING .. " is not found"))
    assert.are.equal(responses, #DB.global_data.responses)
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A missing helper tool stops the request with an error
  it("stops a request that needs grpcurl, and shows an error, when grpcurl is not installed", function()
    CONFIG.set { grpcurl_path = MISSING }
    local responses = #DB.global_data.responses
    open_request { "GRPC localhost:50051 helloworld.Greeter/SayHello" }

    kulala.run()
    vim.wait(3000, function()
      return printed("is not found")
    end, 10)

    assert.is_true(printed("Executable " .. MISSING .. " is not found"))
    assert.are.equal(responses, #DB.global_data.responses)
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A helper command that is missing or fails logs its problem
  it("logs Command not found when the helper command that a GraphQL request uses is not installed", function()
    CONFIG.set { curl_path = MISSING }
    open_request { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" }

    Graphql.download_schema()

    assert.is_true(printed("Command not found: " .. MISSING))
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A helper command that is missing or fails logs its problem
  it("logs the exit status when the helper command really exits with status 3", function()
    local tool = write_tool(dir .. "/exit-3-curl", { "#!/bin/sh", "exit 3" })
    CONFIG.set { curl_path = tool }
    open_request { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" }

    Graphql.download_schema()
    vim.wait(3000, function()
      return printed("Code: 3")
    end, 10)

    assert.is_true(printed("Failed to download GraphQL schema"))
    assert.is_true(printed("Code: 3"))
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: The health check lists each helper tool with its status
  it("lists curl, grpcurl, websocat and openssl, marking websocat missing and the others found", function()
    local grpcurl = write_tool(dir .. "/grpcurl", { "#!/bin/sh", "echo 'grpcurl 1.9.1'" })
    CONFIG.set { grpcurl_path = grpcurl, websocat_path = MISSING }
    local report = new_report()

    HEALTH.check(report)

    local function line_for(name)
      ---@param line kulala.test.ReportLine
      return vim.iter(report.lines):find(function(line)
        return line.message:lower():find("{" .. name .. "}", 1, true) ~= nil
      end)
    end
    for _, name in ipairs { "curl", "grpcurl", "openssl" } do
      assert.are.equal("ok", line_for(name).level)
      assert.is_true(line_for(name).message:find("found", 1, true) ~= nil)
    end
    assert.are.equal("error", line_for("websocat").level)
    assert.is_true(line_for("websocat").message:find("not found", 1, true) ~= nil)
  end)
end)
