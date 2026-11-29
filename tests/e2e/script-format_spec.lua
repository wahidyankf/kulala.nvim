-- End-to-end examples for specs/behaviours/script-format.feature. The body is formatted by the real tool that the
-- contenttypes settings name (jq, xmllint, or a command that is not installed), on the body the loopback server sent.
local CONFIG = require("kulala.config")
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: response body formatting by content type", function()
  local server, scratch

  before_each(function()
    S.fresh {}
    S.own_contenttypes()
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  ---Sends one GET to the route with the content type and body, runs it and returns the result the plugin shows.
  local function show(route, content_type, body)
    server = S.start_server {
      [("GET %s"):format(route)] = { status = 200, headers = { ["Content-Type"] = content_type }, body = body },
    }
    scratch = S.open_scratch({ ["api/request.http"] = { "GET " .. server.url(route) } }, "api/request.http")
    kulala.run()
    S.wait_settled(1)
    return helper.result_text()
  end

  -- @scenario specs/behaviours/script-format.feature: A JSON response body is shown formatted by its Content-Type tool set
  it("a compact JSON body is shown pretty-printed over several lines", function()
    local text = show("/json", "application/json", '{"a":1}')

    assert.is_truthy(text:find('  "a": 1', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A contenttypes key is matched against the response Content-Type value
  it("a contenttypes entry for application/xml formats an XML body with its own settings", function()
    CONFIG.options.contenttypes["application/xml"] = {
      ft = "xml",
      formatter = { "xmllint", "--format", "-" },
    }

    local text = show("/xml", "application/xml; charset=utf-8", "<root><a>1</a></root>")

    assert.is_truthy(text:find("\n  <a>1</a>", 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A string entry such as json reuses the settings of another type
  it("a contenttypes entry whose value is the string json formats the body as JSON", function()
    CONFIG.options.contenttypes["json"] = CONFIG.options.contenttypes["application/json"]
    CONFIG.options.contenttypes["application/x-sample"] = "json"

    local text = show("/sample", "application/x-sample", '{"a":1}')

    assert.is_truthy(text:find('  "a": 1', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A contenttypes key is read as a regular expression
  it("a contenttypes key of application/(json|xml) formats an application/xml body as JSON", function()
    -- the default application/xml entry is an exact key, and an exact key wins over a pattern, so the test removes it
    CONFIG.options.contenttypes["application/xml"] = nil
    CONFIG.options.contenttypes["application/(json|xml)"] = CONFIG.options.contenttypes["application/json"]

    local text = show("/regex", "application/xml", '{"a":1}')

    assert.is_truthy(text:find('  "a": 1', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: The graphql-response+json alias formats a response with that Content-Type
  it("the graphql-response+json alias pretty-prints a compact body", function()
    local text = show("/graphql", "application/graphql-response+json", '{"data":{"a":1}}')

    assert.is_truthy(text:find('  "a": 1', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: When several contenttypes keys match, one of their settings formats the body
  it("with json and application/json both matching, one of the two entries formats the body", function()
    CONFIG.options.contenttypes["json"] = { ft = "json", formatter = { "jq", "." } }

    local text = show("/both", "application/json", '{"a":1}')

    assert.is_truthy(text:find('  "a": 1', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A missing formatter tool shows the body unchanged with no notice
  it("a missing formatter tool shows the body exactly as received, with no notice", function()
    CONFIG.options.contenttypes["application/json"] = {
      ft = "json",
      formatter = { "kulala-formatter-not-installed" },
    }
    server = S.start_server {
      ["GET /plain-json"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = '{"a":1}' },
    }
    scratch = S.open_scratch({ ["api/request.http"] = { "GET " .. server.url("/plain-json") } }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_truthy(helper.result_text():find('{"a":1}', 1, true), helper.result_text())
    assert.is_nil(S.messages():find("not available", 1, true), S.messages())
  end)
end)
