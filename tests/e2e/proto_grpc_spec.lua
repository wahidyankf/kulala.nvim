-- End-to-end examples for proto-grpc.feature, the rows that need no grpcurl binary. The deprecation warning is logged when the
-- request is parsed, and a test reads the output the plugin writes, whether it goes through vim.print or io.write.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

describe("end-to-end: GRPC requests", function()
  local server, scratch, output

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    P.restore_prints()
    server, scratch, output = nil, nil, nil
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A global flag in request metadata logs a deprecation warning
  it("logs a deprecation warning for the @curl-global-insecure flag and still runs the request", function()
    server = P.provider { ["GET /api"] = { status = 200, body = "api ok" } }
    scratch = P.open_request { "# @curl-global-insecure", "GET " .. server.url("/api") }
    output = P.record_output()

    P.run_current()

    assert.is_not_nil(table.concat(output, "\n"):find("The `curl-global-` flags are deprecated", 1, true))
    assert.is_not_nil(P.find_request(server, "GET", "/api"))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A global flag in request metadata logs a deprecation warning
  it("logs a deprecation warning for the @grpc-global-plaintext flag", function()
    local port = P.free_port()
    scratch = P.open_request { "# @grpc-global-plaintext", "GRPC 127.0.0.1:" .. port .. "/svc.Greeter/SayHello", "{}" }
    output = P.record_output()

    require("kulala").run()

    helper.wait_for("the grpc deprecation warning", function()
      return table.concat(output, "\n"):find("The `grpc-global-` flags are deprecated", 1, true) ~= nil
    end, 10000)
  end)
end)
