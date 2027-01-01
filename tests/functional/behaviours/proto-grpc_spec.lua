-- Integration binding for proto-grpc.feature (contract C13, integration level). Requests run through the real parser,
-- command queue, buffers and window. The grpcurl process is the test_helper stub, so no grpcurl or network is used; the
-- output the user sees is read back from the kulala window.
local h = require("test_helper")
local kulala = require("kulala")
local kulala_config = require("kulala.config")
local revert = require("test_helper.replace").revert

describe("grpc behaviours", function()
  local commands, system, curl

  local function ui_text()
    local buf = h.get_kulala_buf()
    return buf > 0 and table.concat(h.get_buf_lines(buf), "\n") or ""
  end

  local function wait_for_ui(fragment)
    vim.wait(3000, function()
      return ui_text():find(fragment, 1, true) ~= nil
    end, 10)
  end

  local function has_output(fragment)
    ---@param line string
    return vim.iter(h.Output.log):any(function(line)
      return line:find(fragment, 1, true) ~= nil
    end)
  end

  local function command_text(cmd)
    return table.concat(cmd, " ")
  end

  before_each(function()
    h.delete_all_bufs()

    stub(vim.fn, "executable", function(_)
      return 1
    end)

    commands = {}
    curl = h.Curl.stub {
      ["*"] = {
        stdout = [[ { "message": "Hello World" } ]],
      },
    }

    system = h.System.stub({ "grpcurl" }, {
      on_call = function(sys)
        table.insert(commands, sys.args.cmd)
        curl.request(sys)
      end,
    })

    h.Output.stub()
    kulala_config.setup { default_view = "headers_body" }
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    h.Output.reset()
    revert(vim.fn, "executable")
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: The describe command returns the service description as the response
  it("shows the service description that grpcurl returns for the describe command", function()
    h.Curl.stub { ["*"] = { stdout = "helloworld.Greeter is a service:\nservice Greeter {\n}" } }
    h.create_buf(
      ([[
      GRPC localhost:50051 describe helloworld.Greeter
    ]]):to_table(true),
      "test.http"
    )

    kulala.run()
    wait_for_ui("service Greeter")

    assert.has_string(command_text(commands[1]), "localhost:50051 describe helloworld.Greeter")
    assert.has_string(ui_text(), "service Greeter {")
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: The list command runs without a method name and returns the services
  it("runs list without a method name and shows the services that the server offers", function()
    h.Curl.stub { ["*"] = { stdout = "helloworld.Greeter\nrouteguide.RouteGuide" } }
    h.create_buf(
      ([[
      GRPC localhost:50051 list
    ]]):to_table(true),
      "test.http"
    )

    kulala.run()
    wait_for_ui("routeguide.RouteGuide")

    assert.are.equal("list", commands[1][#commands[1]])
    assert.has_string(command_text(commands[1]), "localhost:50051 list")
    assert.has_string(ui_text(), "helloworld.Greeter")
    assert.has_string(ui_text(), "routeguide.RouteGuide")
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: Flags in the Shared block apply to every GRPC request in the file
  it("gives both GRPC requests of the file the plaintext flag from the Shared block", function()
    h.create_buf(
      ([[
      ### Shared
      # @grpc-plaintext

      ###

      GRPC localhost:50051 helloworld.Greeter/SayHello

      ###

      GRPC localhost:50051 helloworld.Greeter/SayHello
    ]]):to_table(true),
      "test.http"
    )

    kulala.run_all()
    vim.wait(3000, function()
      return #commands == 2
    end, 10)

    assert.are.equal(2, #commands)
    assert.is_true(vim.tbl_contains(commands[1], "-plaintext"))
    assert.is_true(vim.tbl_contains(commands[2], "-plaintext"))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A gRPC response has a content type that depends on the outcome
  it("shows the content type application/json for a call that returns a reply", function()
    h.create_buf(
      ([[
      GRPC localhost:50051 helloworld.Greeter/SayHello
    ]]):to_table(true),
      "test.http"
    )

    kulala.run()
    wait_for_ui("Content-Type: application/json")

    assert.has_string(ui_text(), "Content-Type: application/json")
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A gRPC response has a content type that depends on the outcome
  it("shows the content type kulala/grpc_error for a call that fails with an error", function()
    h.Curl.stub { ["*"] = { code = 1, errors = "ERROR: rpc error: code = Unknown" } }
    h.create_buf(
      ([[
      GRPC localhost:50051 helloworld.Greeter/SayHello
    ]]):to_table(true),
      "test.http"
    )

    kulala.run()
    wait_for_ui("Content-Type: kulala/grpc_error")

    assert.has_string(ui_text(), "Content-Type: kulala/grpc_error")
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A global flag in request metadata logs a deprecation warning
  it("logs the deprecation warning when a request has the @curl-global-insecure flag", function()
    system.reset()
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        table.insert(commands, sys.args.cmd)
        curl.request(sys)
      end,
    })
    h.create_buf(
      ([[
      # @curl-global-insecure
      GET https://api.example.com/status
    ]]):to_table(true),
      "test.http"
    )

    kulala.run()
    vim.wait(3000, function()
      return has_output("`curl-global-` flags are deprecated")
    end, 10)

    assert.is_true(has_output("`curl-global-` flags are deprecated"))
  end)

  -- @scenario specs/behaviours/proto-grpc.feature: A global flag in request metadata logs a deprecation warning
  it("logs the deprecation warning when a request has the @grpc-global-plaintext flag", function()
    h.create_buf(
      ([[
      # @grpc-global-plaintext
      GRPC localhost:50051 helloworld.Greeter/SayHello
    ]]):to_table(true),
      "test.http"
    )

    kulala.run()
    vim.wait(3000, function()
      return has_output("`grpc-global-` flags are deprecated")
    end, 10)

    assert.is_true(has_output("`grpc-global-` flags are deprecated"))
  end)
end)
