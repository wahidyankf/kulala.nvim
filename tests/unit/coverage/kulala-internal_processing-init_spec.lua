-- Unit coverage for lua/kulala/internal_processing/init.lua: the redirect of a response body to a file, which formats
-- a JSON body with the configured formatter. The copy and the formatter process are doubles that record their calls.
local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Fs = require("kulala.utils.fs")
local Globals = require("kulala.globals")
local Logger = require("kulala.logger")
local Processing = require("kulala.internal_processing")
local Shell = require("kulala.cmd.shell_utils")
local Std = require("unit.coverage.stdlib_doubles")

describe("redirect of a JSON response body", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    Config.options.format_json_on_redirect = true
    D.files[Globals.BODY_FILE] = '{"a":1}'
  end)

  after_each(function()
    Std.restore()
    snapshot:revert()
    D.reset()
  end)

  it("copies the body to the file and formats it with the JSON formatter", function()
    local copy = Std.replace(
      Fs,
      "copy_file",
      spy.new(function()
        return true
      end)
    )
    local run = Std.replace(
      Shell,
      "run",
      spy.new(function(_, _, on_done)
        on_done()
      end)
    )
    local info = stub(Logger, "info")

    Processing.redirect_response_body_to_file { { file = "/unit/p/out.json", overwrite = true } }

    assert.spy(copy).was_called_with(Globals.BODY_FILE, "/unit/p/out.json")
    local cmd = run.calls[1].vals[1]
    assert.is_same("sh", cmd[1])
    assert.is_truthy(cmd[3]:find("jq .", 1, true), cmd[3])
    assert.is_truthy(cmd[3]:find("> '/unit/p/out.json'", 1, true), cmd[3])
    assert.stub(info).was_called_with("Formatted JSON response in: /unit/p/out.json")
  end)

  -- @scenario specs/behaviours/http-redirect-response.feature: A function formatter for JSON leaves the redirected response body unformatted
  it("leaves the copied body as it is when the JSON formatter is a function, not a command", function()
    Config.options.contenttypes["application/json"].formatter = function(body)
      return body:upper()
    end
    Std.replace(Fs, "copy_file", function(source, destination)
      D.files[destination] = D.files[source]
      return true
    end)
    local run = Std.replace(Shell, "run", spy.new(function() end))

    Processing.redirect_response_body_to_file { { file = "/unit/p/out.json", overwrite = true } }

    assert.is_same('{"a":1}', D.files["/unit/p/out.json"])
    assert.spy(run).was_not_called()
  end)

  it("uses the content type that a header names exactly, before a pattern that also matches it", function()
    local config = Processing.get_config_contenttype { ["Content-Type"] = "application/graphql-response+json" }

    assert.is_same("json", config.ft)
  end)
end)
