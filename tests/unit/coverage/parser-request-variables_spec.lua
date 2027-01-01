-- Plain unit spec for kulala.parser.request_variables (coverage batch c): the response paths that a configured path
-- resolver answers, and a cookie path that is not stored. The process runner is doubled.
local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local RequestVariables = require("kulala.parser.request_variables")
local Shell = require("kulala.cmd.shell_utils")
local stored_response = require("test_helper.fixtures").stored_response

describe("kulala.parser.request_variables response paths", function()
  local runs, snapshot

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    runs = {}
    DB.global_data.responses = {
      stored_response {
        name = "login",
        body = '{"token":"abc"}',
        headers_tbl = { ["content-type"] = "application/json" },
        cookies = { session = "s1" },
      },
    }
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  it("answers a body path with the configured command, fed the response body", function()
    Config.options.contenttypes["application/json"].pathresolver = { "jq", "{{path}}" }
    stub(Shell, "run", function(cmd, opts)
      table.insert(runs, { cmd = cmd, opts = opts })
      return { stdout = "abc" }
    end)

    assert.equal("abc", RequestVariables.parse("login.response.body.token"))
    assert.same({ "jq", "token" }, runs[1].cmd)
    assert.equal('{"token":"abc"}', runs[1].opts.stdin)
  end)

  it("answers nothing when the configured command does not run", function()
    Config.options.contenttypes["application/json"].pathresolver = { "jq", "{{path}}" }
    stub(Shell, "run", function()
      return nil
    end)

    assert.is_nil(RequestVariables.parse("login.response.body.token"))
  end)

  it("answers a stored cookie by name and nothing for a cookie that is not stored", function()
    assert.equal("s1", RequestVariables.parse("login.response.cookies.session"))
    assert.is_nil(RequestVariables.parse("login.response.cookies.missing"))
  end)
end)
