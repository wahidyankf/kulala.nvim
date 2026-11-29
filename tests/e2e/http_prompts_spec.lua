-- End-to-end examples for prompts. The answer is typed at the real input prompt, and the request the server receives
-- carries it. The prompts are recorded through the real input functions, so the text and hiding of each prompt are observed.
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP prompts", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    helper.restore_prompts()
    helper.restore_log()
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/http-prompts.feature: A prompt tag asks for a value before the request is sent
  it("asks for the variable before the request is sent and sends the answer", function()
    server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
    local prompts = helper.record_prompts()
    scratch = helper.open_http_file {
      "# @prompt userName",
      "POST " .. server.url("/echo"),
      "Content-Type: text/plain",
      "",
      "{{userName}}",
    }
    helper.type_at_prompt("ada")
    kulala.run()
    helper.wait_for_settle()

    assert.are.equal(1, #prompts)
    assert.is_false(prompts[1].secret)
    assert.is_not_nil(prompts[1].prompt:find("userName", 1, true))
    assert.are.equal(1, #server.requests)
    assert.are.equal("ada", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-prompts.feature: A secret tag asks for a value with hidden input
  it("asks for the secret through the hidden input and sends the answer", function()
    server = helper.start_server { ["GET /keys"] = { status = 200, body = "{}" } }
    local prompts = helper.record_prompts()
    scratch = helper.open_http_file {
      "# @secret apiKey",
      "GET " .. server.url("/keys"),
      "X-Key: {{apiKey}}",
    }
    helper.type_at_prompt("s3cret-value")
    kulala.run()
    helper.wait_for_settle()

    assert.are.equal(1, #prompts)
    assert.is_true(prompts[1].secret)
    assert.is_not_nil(prompts[1].prompt:find("apiKey", 1, true))
    assert.are.equal("s3cret-value", server.requests[1].headers["x-key"])
  end)

  -- @scenario specs/behaviours/http-prompts.feature: A cancelled prompt skips that request and the later requests
  it("skips the requests after a cancelled prompt", function()
    server = helper.start_server {
      ["GET /first"] = { status = 200, body = "{}" },
      ["GET /second"] = { status = 200, body = "{}" },
      ["GET /third"] = { status = 200, body = "{}" },
    }
    scratch = helper.open_http_file {
      "GET " .. server.url("/first"),
      "",
      "###",
      "# @prompt token",
      "GET " .. server.url("/second"),
      "",
      "###",
      "GET " .. server.url("/third"),
    }
    helper.type_at_prompt("\27", false)
    kulala.run_all()
    helper.wait_for_settle()

    assert.are.equal(1, #server.requests)
    assert.are.equal("/first", server.requests[1].target)
  end)
end)
