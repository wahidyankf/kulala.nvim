-- Plain unit spec for the curl client of kulala.cmd.tcp (coverage batch c). The process runner is doubled, so the
-- test sees the command line that would run and the options that reach the runner.
local Config = require("kulala.config")
local Shell = require("kulala.cmd.shell_utils")
local Tcp = require("kulala.cmd.tcp")

describe("kulala.cmd.tcp client request", function()
  local runs, snapshot

  before_each(function()
    snapshot = assert:snapshot()
    runs = {}
    stub(Shell, "run", function(cmd, params, on_exit)
      table.insert(runs, { cmd = cmd, params = params, on_exit = on_exit })
      return "system-object"
    end)
  end)

  after_each(function()
    snapshot:revert()
  end)

  it("runs a GET with no headers or body by default", function()
    local result = Tcp.client.request("https://example.test/token")

    assert.same({ Config.get().curl_path, "-s", "-X", "GET", "https://example.test/token" }, runs[1].cmd)
    assert.is_true(runs[1].params.sync)
    assert.equal("system-object", result)
  end)

  it("passes the method, header, body and callback to the runner", function()
    local on_exit = function() end

    Tcp.client.request("https://example.test/token", {
      method = "POST",
      headers = { Accept = "application/json" },
      body = "grant_type=refresh",
    }, on_exit)

    assert.same({
      Config.get().curl_path,
      "-s",
      "-X",
      "POST",
      "-H",
      "Accept: application/json",
      "-d",
      "grant_type=refresh",
      "https://example.test/token",
    }, runs[1].cmd)
    assert.equal(on_exit, runs[1].on_exit)
  end)
end)
