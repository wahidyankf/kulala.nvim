local D = require("unit.behaviours.doubles")

describe("HTTP prompts", function()
  before_each(function()
    D.install()
  end)

  after_each(function()
    D.reset()
  end)

  -- @scenario specs/behaviours/http-prompts.feature: A secret tag asks for a value with hidden input
  it("asks for the secret through the hidden prompt, then sends the request", function()
    D.answers["Enter value for variable [apiKey]: "] = "s3cret"

    local res = D.run { "# @secret apiKey", "GET https://example.com/keys" }

    assert.are.same({
      "secret: Enter value for variable [apiKey]: ",
      "send: https://example.com/keys",
    }, res.events)
    assert.are.same({ true }, res.results)
  end)

  -- @scenario specs/behaviours/http-prompts.feature: A cancelled prompt skips that request and the later requests
  it("sends only the first request when the second prompt is cancelled", function()
    local res = D.run {
      "GET https://example.com/first",
      "",
      "###",
      "# @prompt token",
      "GET https://example.com/second",
      "",
      "###",
      "GET https://example.com/third",
    }

    assert.are.same({
      "send: https://example.com/first",
      "ask: Enter value for variable [token]: ",
    }, res.events)
    assert.are.same({ true, false }, res.results)
  end)

  -- @scenario specs/behaviours/http-prompts.feature: A prompt tag asks for a value before the request is sent
  it("asks for userName before the request is sent and sends the answer", function()
    D.answers["Enter value for variable [userName]: "] = "ada"

    local res = D.run {
      "# @prompt userName",
      "POST https://example.com/users",
      "Content-Type: text/plain",
      "",
      "{{userName}}",
    }

    assert.are.same({
      "ask: Enter value for variable [userName]: ",
      "send: https://example.com/users",
    }, res.events)
    assert.are.same("ada", D.body_of(res.sent[1]))
  end)
end)
