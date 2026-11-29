-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local D = require("unit.behaviours.doubles")

describe("HTTP request variables", function()
  before_each(function()
    D.install()
  end)

  after_each(function()
    D.reset()
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A named response body path reads a value from an earlier response
  it("sends the token that the earlier response body holds", function()
    D.replies["https://example.com/login"] = {
      headers = "HTTP/1.1 200 OK\nContent-Type: application/json\n",
      body = '{"token": "abc"}',
    }

    local res = D.run {
      "# @name login",
      "POST https://example.com/login",
      "",
      "###",
      "# @name later",
      "POST https://example.com/later",
      "",
      '{"auth": "{{login.response.body.$.token}}"}',
    }

    assert.are.same({ true, true }, res.results)
    assert.are.same('{"auth": "abc"}', D.body_of(res.sent[2]))
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A named request header reference reads a header that the request sent
  it("sends the X-Trace value that the named request sent", function()
    local res = D.run {
      "# @name login",
      "POST https://example.com/login",
      "X-Trace: t-9",
      "",
      "###",
      "# @name later",
      "POST https://example.com/later",
      "Content-Type: text/plain",
      "",
      "{{login.request.headers.X-Trace}}",
    }

    assert.are.same({ true, true }, res.results)
    assert.are.same("t-9", D.body_of(res.sent[2]))
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: Response header lookup ignores name case and uses the first value
  it("reads the first X-Rate value of the response whatever the case of the name", function()
    D.replies["https://example.com/login"] = {
      headers = "HTTP/1.1 200 OK\nX-Rate: 5\nX-Rate: 6\n",
      body = "{}",
    }

    local res = D.run {
      "# @name login",
      "POST https://example.com/login",
      "",
      "###",
      "# @name later",
      "POST https://example.com/later",
      "Content-Type: text/plain",
      "",
      "{{login.response.headers.x-rate}}",
    }

    assert.are.same({ true, true }, res.results)
    assert.are.same("5", D.body_of(res.sent[2]))
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A cookie value is read from a named response
  it("reads the sid cookie value that the named response set", function()
    D.replies["https://example.com/login"] = {
      cookies = "example.com\tFALSE\t/\tFALSE\t0\tsid\tabc\n",
      body = "{}",
    }

    local res = D.run {
      "# @name login",
      "POST https://example.com/login",
      "",
      "###",
      "# @name later",
      "POST https://example.com/later",
      "Content-Type: text/plain",
      "",
      "{{login.response.cookies.sid.value}}",
    }

    assert.are.same({ true, true }, res.results)
    assert.are.same("abc", D.body_of(res.sent[2]))
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A reference to a request that has not been run is sent as text
  it("sends the unresolved reference as plain text when no such request has run", function()
    local res = D.run {
      "POST https://example.com/echo",
      "Content-Type: text/plain",
      "",
      "{{later.response.body.$.id}}",
    }

    assert.are.same("{{later.response.body.$.id}}", D.body_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A whole response body reference gives the full body text
  it("sends the whole response body text of the named request", function()
    D.replies["https://example.com/login"] = {
      body = '{"token": "abc"}',
    }

    local res = D.run {
      "# @name login",
      "POST https://example.com/login",
      "",
      "###",
      "# @name later",
      "POST https://example.com/later",
      "Content-Type: text/plain",
      "",
      "{{login.response.body.*}}",
    }

    assert.are.same({ true, true }, res.results)
    assert.are.same('{"token": "abc"}', D.body_of(res.sent[2]))
  end)
end)
