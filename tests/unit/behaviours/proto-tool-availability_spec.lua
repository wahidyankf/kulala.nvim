-- Unit binding for proto-tool-availability.feature (contract C13). Requests run through the real parser and command
-- queue, and the tools are doubled by name: an installed tool is found, a missing one is not. curl's exit status is the
-- doubles' reply. The messages the user sees are captured. No process, file or network is touched.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local Graphql = require("kulala.graphql")
local HEALTH = require("kulala.health")
local Logger = require("kulala.logger")
-- Loaded before any test runs: the first load of the plugin modules reads their stdpath, which the hermetic helper refuses.
require("kulala")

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

local logged

local function has_log(level, fragment)
  ---@param entry kulala.test.Notice
  return vim.iter(logged):any(function(entry)
    return entry.level == level and entry.message:find(fragment, 1, true) ~= nil
  end)
end

-- Opens a scratch buffer as a request file, makes it current, and returns the buffer.
local function open_http(lines, name)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, name)
  vim.api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = "http"
  DB.set_current_buffer(buf)
  return buf
end

describe("Helper tools needed by requests", function()
  local snapshot, installed

  before_each(function()
    D.install()
    D.cur_dir = "/work/api"
    D.replies["*"] = { headers = "HTTP/1.1 200 OK\n\n", body = "{}", code = 0, stats = '{ "response_code": 200 }' }
    D.files[FS.get_plugin_path { "graphql", "introspection.graphql" }] = "query IntrospectionQuery { __typename }"
    snapshot = assert:snapshot()
    logged = {}
    installed = { curl = true, grpcurl = true, openssl = true, pnpm = true }

    stub(vim.fn, "executable", function(name)
      return installed[name] and 1 or 0
    end)
    stub(Logger, "log", function(message, level)
      table.insert(logged, { message = message, level = level })
    end)
    CONFIG.set { debug = true }
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A missing helper tool stops the request with an error
  it("stops a request that needs curl with an error when curl is not installed", function()
    installed.curl = nil

    local run = D.run { "GET https://api.example.com/status" }

    assert.are.equal(0, #run.sent)
    assert.is_true(has_log(vim.log.levels.ERROR, "Executable curl is not found"))
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A missing helper tool stops the request with an error
  it("stops a request that needs grpcurl with an error when grpcurl is not installed", function()
    installed.grpcurl = nil

    local run = D.run { "GRPC localhost:50051 helloworld.Greeter/SayHello" }

    assert.are.equal(0, #run.sent)
    assert.is_true(has_log(vim.log.levels.ERROR, "Executable grpcurl is not found"))
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A helper command that is missing or fails logs its problem
  it("logs Command not found when the helper command that a GraphQL request uses is not installed", function()
    installed.curl = nil
    open_http(
      { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" },
      "/work/api/requests.http"
    )

    Graphql.download_schema()

    assert.is_true(has_log(vim.log.levels.ERROR, "Command not found: curl"))
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A helper command that is missing or fails logs its problem
  it("logs the exit status when the helper command exits with status 3", function()
    D.replies["*"] = { code = 3, stdout = "", stderr = "" }
    open_http(
      { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" },
      "/work/api/requests.http"
    )

    Graphql.download_schema()

    assert.is_true(has_log(vim.log.levels.ERROR, "Code: 3"))
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: The health check lists each helper tool with its status
  it("lists curl, grpcurl, websocat and openssl, marking websocat missing and the others found", function()
    installed.websocat = nil
    stub(vim.uv, "os_uname", function()
      return { sysname = "Linux", release = "6.8.0-test" }
    end)
    stub(FS, "command_exists", function(name)
      return installed[name] == true
    end)
    stub(FS, "command_path", function(name)
      return "/usr/bin/" .. name
    end)
    stub(vim, "system", function()
      return {
        wait = function()
          return { stdout = "tool 1.2.3\n", stderr = "" }
        end,
      }
    end)
    local report = new_report()

    HEALTH.check(report)

    local function line_for(name)
      ---@param line kulala.test.ReportLine
      return vim.iter(report.lines):find(function(line)
        return line.message:lower():find("{" .. name .. "}", 1, true) ~= nil
          or line.message:lower():find("{" .. name .. "} ", 1, true) ~= nil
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
