-- End-to-end examples for helper tools. A helper that is missing is missing for real: its name is not on the PATH, or its
-- configured path does not exist. A helper that fails exits with its real status, which the plugin logs.
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: helper tools needed by requests", function()
  local server, scratch
  local original_path = vim.env.PATH

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    helper.restore_log()
    vim.env.PATH = original_path
    server, scratch = nil, nil
  end)

  ---Runs the request at the cursor and waits for the queue to settle.
  local function run_request()
    kulala.run()
    helper.wait_for_settle()
  end

  -- @scenario specs/behaviours/proto-tool-availability.feature: A missing helper tool stops the request with an error
  it("stops a request whose curl is not installed and shows an error", function()
    helper.fresh_state { curl_path = "curl-not-installed-here" }
    local notices = helper.record_log()
    server = helper.start_server { ["GET /check"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file { "GET " .. server.url("/check") }
    run_request()

    assert.are.equal(0, #server.requests)
    ---@param n kulala.test.Notice
    local failed = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.ERROR and n.message:find("curl-not-installed-here is not found", 1, true) ~= nil
    end)
    assert.is_not_nil(failed, "no error says curl is not found")
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A missing helper tool stops the request with an error
  it("stops a GRPC request whose grpcurl is not installed and shows an error", function()
    helper.fresh_state { grpcurl_path = "grpcurl-not-installed-here" }
    local notices = helper.record_log()
    scratch = helper.open_http_file { "GRPC localhost:9 helloworld.Greeter/SayHello" }
    run_request()

    ---@param n kulala.test.Notice
    local failed = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.ERROR
        and n.message:find("grpcurl-not-installed-here is not found", 1, true) ~= nil
    end)
    assert.is_not_nil(failed, "no error says grpcurl is not found")
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A helper command that is missing or fails logs its problem
  it("logs Command not found when the helper command is not installed", function()
    -- curl is named by its full path, so the request still runs without the PATH that holds jq
    helper.fresh_state { curl_path = "/usr/bin/curl" }
    local notices = helper.record_log()
    server = helper.start_server {
      ["GET /json"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"a": 1}' },
    }
    local empty_bin = vim.fn.tempname()
    vim.fn.mkdir(empty_bin, "p")
    scratch = helper.open_http_file { "# @jq .", "GET " .. server.url("/json") }
    vim.env.PATH = empty_bin
    run_request()
    vim.env.PATH = original_path
    vim.fn.delete(empty_bin, "rf")

    assert.are.equal(1, #server.requests)
    ---@param n kulala.test.Notice
    local missing = vim.iter(notices):find(function(n)
      return n.message:find("Command not found", 1, true) ~= nil
    end)
    assert.is_not_nil(missing, "no log says Command not found")
  end)

  -- @scenario specs/behaviours/proto-tool-availability.feature: A helper command that is missing or fails logs its problem
  it("logs the exit status of a helper command that exits with status 3", function()
    local notices = helper.record_log()
    server = helper.start_server {
      ["GET /json"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"a": 1}' },
    }
    scratch = helper.open_http_file { "# @stdin-cmd exit 3", "GET " .. server.url("/json") }
    run_request()

    assert.are.equal(1, #server.requests)
    ---@param n kulala.test.Notice
    local failed = vim.iter(notices):find(function(n)
      return n.message:find("Code: 3", 1, true) ~= nil
    end)
    assert.is_not_nil(failed, "no log says Code: 3")
  end)
end)
