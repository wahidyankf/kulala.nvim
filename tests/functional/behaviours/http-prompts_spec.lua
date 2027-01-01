local CONFIG = require("kulala.config")
local h = require("test_helper")
local kulala = require("kulala")
local replace = require("test_helper.replace").replace

-- Writes a document to a real file in a new temp directory and opens it, so the buffer has a real path.
local function open_document(lines)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/prompts.http"
  vim.fn.writefile(lines, path)
  vim.cmd.edit(path)
  return dir
end

describe("HTTP prompts (behaviours)", function()
  local curl, system, output, dir
  local asked, sent
  local real_input, real_inputsecret

  before_each(function()
    h.delete_all_bufs()
    asked, sent = {}, {}

    real_input, real_inputsecret = vim.fn.input, vim.fn.inputsecret
    replace(vim.fn, "input", function(prompt)
      table.insert(asked, "input: " .. prompt)
      return "" -- an empty answer cancels the prompt
    end)
    replace(vim.fn, "inputsecret", function(prompt)
      table.insert(asked, "secret: " .. prompt)
      return "s3cret"
    end)

    output = h.Output.stub()
    curl = h.Curl.stub {}
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        table.insert(sent, vim.deepcopy(sys.args.cmd))
        curl.request(sys)
      end,
    })

    CONFIG.setup { debug = true }
  end)

  after_each(function()
    vim.fn.input, vim.fn.inputsecret = real_input, real_inputsecret
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.setup {}
    if dir then vim.fn.delete(dir, "rf") end
  end)

  -- @scenario specs/behaviours/http-prompts.feature: A secret tag asks for a value with hidden input
  it("asks for the secret with the hidden prompt before the request is sent", function()
    dir = open_document { "# @secret apiKey", "GET https://example.com/keys" }
    curl.stub { ["https://example.com/keys"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    assert.are.same({ "secret: Enter value for variable [apiKey]: " }, asked)
    assert.are.same({ "https://example.com/keys" }, curl.requests)
  end)

  -- @scenario specs/behaviours/http-prompts.feature: A cancelled prompt skips that request and the later requests
  it("sends the first request only when the prompt of the second is cancelled", function()
    dir = open_document {
      "GET https://example.com/first",
      "",
      "###",
      "# @prompt token",
      "GET https://example.com/second",
      "",
      "###",
      "GET https://example.com/third",
    }
    curl.stub { ["*"] = { body = "{}" } }

    kulala.run_all()
    system:wait(3000, function()
      return curl.requests_no >= 1
    end)
    vim.wait(300) -- a bounded wait: a later request, if one were queued, would be sent in this window

    assert.are.same({ "https://example.com/first" }, curl.requests)
    assert.are.same({ "input: Enter value for variable [token]: " }, asked)
  end)

  -- @scenario specs/behaviours/http-prompts.feature: A prompt tag asks for a value before the request is sent
  it("asks for userName before the request is sent and sends the answer", function()
    local sent_when_asked
    replace(vim.fn, "input", function(prompt)
      table.insert(asked, "input: " .. prompt)
      sent_when_asked = #sent
      return "ada"
    end)
    dir = open_document {
      "# @prompt userName",
      "POST https://example.com/users",
      "",
      "{{userName}}",
    }
    curl.stub { ["https://example.com/users"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    local flag_at = vim.iter(ipairs(sent[1])):find(function(_, arg)
      return arg == "--data-binary"
    end)
    assert.are.same({ "input: Enter value for variable [userName]: " }, asked)
    assert.are.same(0, sent_when_asked)
    assert.are.same({ "ada" }, vim.fn.readfile(sent[1][flag_at + 1]:sub(2)))
  end)
end)
