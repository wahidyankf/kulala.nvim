-- Unit binding for proto-grpc.feature (contract C13). Each GRPC request runs through the real parser and command
-- queue. The grpcurl process is the curl double of tests/unit/behaviours/doubles.lua: it records the command and
-- answers with the reply that the test chose. The response and the warnings are read back from the plugin state.
-- No process, file or network is touched.
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local FS = require("kulala.utils.fs")
local Logger = require("kulala.logger")
-- Loaded before any test runs: the first load of the plugin modules reads their stdpath, which the hermetic helper refuses.
require("kulala")

-- The grpcurl commands that a run started, in order.
local function grpc_commands(run)
  return vim
    .iter(run.sent)
    :filter(function(cmd)
      return cmd[1] == "grpcurl"
    end)
    :totable()
end

local function last_grpc(run)
  local cmds = grpc_commands(run)
  return cmds[#cmds]
end

-- True when the values follow each other in the command, in this order.
local function has_sequence(cmd, ...)
  local want = { ... }
  for start = 1, #cmd - #want + 1 do
    local found = true
    for i, value in ipairs(want) do
      if cmd[start + i - 1] ~= value then
        found = false
        break
      end
    end
    if found then return true end
  end
  return false
end

-- The response of the last request that ran.
local function last_response()
  local responses = DB.global_data.responses
  return responses[#responses]
end

describe("GRPC requests", function()
  local snapshot, logged

  local function has_log(level, fragment)
    ---@param entry kulala.test.Notice
    return vim.iter(logged):any(function(entry)
      return entry.level == level and entry.message:find(fragment, 1, true) ~= nil
    end)
  end

  before_each(function()
    D.install()
    D.replies["*"] = { headers = "HTTP/1.1 200 OK\n\n", body = "", code = 0, stats = '{ "response_code": 200 }' }
    snapshot = assert:snapshot()
    logged = {}
    stub(Logger, "log", function(message, level)
      table.insert(logged, { message = message, level = level })
    end)
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A GRPC line calls the method with the address and the JSON body
  it("calls the method on the address and sends the JSON body as the data", function()
    local run = D.run { "GRPC localhost:50051 helloworld.Greeter/SayHello", "", '{"name": "world"}' }

    local cmd = last_grpc(run)
    assert.is_true(has_sequence(cmd, "localhost:50051", "helloworld.Greeter/SayHello"))
    assert.is_true(has_sequence(cmd, "-d", '{"name": "world"}'))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: The describe command returns the service description as the response
  it("returns the description that grpcurl prints as the response body", function()
    D.replies["*"].stats = "helloworld.Greeter is a service:\nservice Greeter {\n}"

    local run = D.run { "GRPC localhost:50051 describe helloworld.Greeter" }

    assert.is_true(has_sequence(last_grpc(run), "localhost:50051", "describe", "helloworld.Greeter"))
    assert.is_truthy(last_response().body:find("service Greeter", 1, true))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: The list command runs without a method name and returns the services
  it("runs list on the address without a method name and returns the service names", function()
    D.replies["*"].stats = "helloworld.Greeter\nrouteguide.RouteGuide"

    local run = D.run { "GRPC localhost:50051 list" }

    local cmd = last_grpc(run)
    assert.are.equal("list", cmd[#cmd])
    assert.are.equal("localhost:50051", cmd[#cmd - 1])
    assert.is_truthy(last_response().body:find("helloworld.Greeter", 1, true))
    assert.is_truthy(last_response().body:find("routeguide.RouteGuide", 1, true))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: Request headers are sent as gRPC metadata
  it("passes each request header to grpcurl as a metadata flag with its value", function()
    local run = D.run { "GRPC localhost:50051 helloworld.Greeter/SayHello", "x-api-key: key-42" }

    assert.is_true(has_sequence(last_grpc(run), "-H", "x-api-key:key-42"))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A grpc flag in the request metadata is passed to the call
  it("passes the import path of a grpc metadata flag to the call", function()
    local run = D.run { "# @grpc-import-path ../protos", "GRPC localhost:50051 helloworld.Greeter/SayHello" }

    -- the path is taken from the request file's directory (/ws/http in the doubles)
    local import_path = FS.get_file_path("../protos")
    assert.is_true(import_path:find("/ws/", 1, true) == 1)
    assert.is_true(has_sequence(last_grpc(run), "-import-path", import_path))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: The grpc-plaintext metadata makes the call without TLS
  it("adds the plaintext flag to the call when the request has grpc-plaintext metadata", function()
    local run = D.run { "# @grpc-plaintext", "GRPC localhost:50051 helloworld.Greeter/SayHello" }

    assert.is_true(vim.tbl_contains(last_grpc(run), "-plaintext"))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: Flags in the Shared block apply to every GRPC request in the file
  it("gives every GRPC request in the file the plaintext flag from the Shared block", function()
    local run = D.run {
      "### Shared",
      "# @grpc-plaintext",
      "",
      "###",
      "",
      "GRPC localhost:50051 helloworld.Greeter/SayHello",
      "",
      "###",
      "",
      "GRPC localhost:50051 helloworld.Greeter/SayHello",
    }

    local cmds = grpc_commands(run)
    assert.are.equal(2, #cmds)
    assert.is_true(vim.tbl_contains(cmds[1], "-plaintext"))
    assert.is_true(vim.tbl_contains(cmds[2], "-plaintext"))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: Variables in the GRPC line are replaced before the call
  it("replaces the variables in the GRPC line before the call", function()
    local run = D.run {
      "@address=localhost:50051",
      "@service=helloworld.Greeter",
      "",
      "GRPC {{address}} {{service}}/SayHello",
    }

    assert.is_true(has_sequence(last_grpc(run), "localhost:50051", "helloworld.Greeter/SayHello"))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A gRPC response has a content type that depends on the outcome
  it("gives a reply the content type application/json", function()
    D.run { "GRPC localhost:50051 helloworld.Greeter/SayHello" }

    assert.is_truthy(last_response().headers:find("Content-Type: application/json", 1, true))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A gRPC response has a content type that depends on the outcome
  it("gives a call that fails with an error the content type kulala/grpc_error", function()
    D.replies["*"] = { code = 1, stats = '{ "response_code": 500 }' }
    local curl_system = vim.system
    -- grpcurl writes its error to stderr, which the process callback collects while the process runs
    stub(vim, "system", function(cmd, opts, on_exit)
      if cmd[1] == "grpcurl" then opts.stderr(nil, "ERROR: rpc error: code = Unknown\n") end
      return curl_system(cmd, opts, on_exit)
    end)

    D.run { "GRPC localhost:50051 helloworld.Greeter/SayHello" }

    assert.is_truthy(last_response().headers:find("Content-Type: kulala/grpc_error", 1, true))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A global flag in request metadata logs a deprecation warning
  it("logs a deprecation warning for the @curl-global-insecure flag", function()
    D.run { "# @curl-global-insecure", "GET https://api.example.com/status" }

    assert.is_true(has_log(vim.log.levels.WARN, "`curl-global-` flags are deprecated"))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A global flag in request metadata logs a deprecation warning
  it("logs a deprecation warning for the @grpc-global-plaintext flag", function()
    D.run { "# @grpc-global-plaintext", "GRPC localhost:50051 helloworld.Greeter/SayHello" }

    assert.is_true(has_log(vim.log.levels.WARN, "`grpc-global-` flags are deprecated"))
  end)
end)
