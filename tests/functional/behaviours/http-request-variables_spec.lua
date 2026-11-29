-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
---@diagnostic disable: undefined-field
local CONFIG = require("kulala.config")
local h = require("test_helper")
local kulala = require("kulala")

-- Writes a document to a real file in a new temp directory and opens it, so the buffer has a real path.
local function open_document(lines)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile(lines, dir .. "/vars.http")
  vim.cmd.edit(dir .. "/vars.http")
  return dir
end

-- The body that a sent curl command uploads, read from its real body file.
local function uploaded_body(cmd)
  for i, arg in ipairs(cmd) do
    if arg == "--data-binary" then return table.concat(vim.fn.readfile(cmd[i + 1]:sub(2)), "\n") end
  end
end

describe("HTTP request variables (behaviours)", function()
  local curl, system, output, dir
  local sent

  before_each(function()
    h.delete_all_bufs()
    sent = {}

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
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.setup {}
    if dir then vim.fn.delete(dir, "rf") end
    dir = nil
  end)

  -- Runs the two requests of the document in order, then waits until both have been sent.
  local function run_both()
    kulala.run_all()
    system:wait(3000, function()
      return curl.requests_no >= 2
    end)
  end

  -- @scenario specs/behaviours/http-request-variables.feature: A named request header reference reads a header that the request sent
  it("sends the X-Trace value that the named request sent", function()
    dir = open_document {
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
    curl.stub { ["*"] = { body = "{}" } }

    run_both()

    assert.are.same("t-9", uploaded_body(sent[2]))
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: Response header lookup ignores name case and uses the first value
  it("reads the first X-Rate value of the response whatever the case of the name", function()
    dir = open_document {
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
    curl.stub {
      ["https://example.com/login"] = { headers = "HTTP/1.1 200 OK\nX-Rate: 5\nX-Rate: 6\n", body = "{}" },
      ["https://example.com/later"] = { body = "{}" },
    }

    run_both()

    assert.are.same("5", uploaded_body(sent[2]))
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A cookie value is read from a named response
  it("reads the sid cookie value that the named response set", function()
    dir = open_document {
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
    curl.stub {
      ["https://example.com/login"] = { cookies = "example.com\tFALSE\t/\tFALSE\t0\tsid\tabc\n", body = "{}" },
      ["https://example.com/later"] = { body = "{}" },
    }

    run_both()

    assert.are.same("abc", uploaded_body(sent[2]))
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A reference to a request that has not been run is sent as text
  it("sends the unresolved reference as plain text when no such request has run", function()
    dir = open_document {
      "POST https://example.com/echo",
      "Content-Type: text/plain",
      "",
      "{{later.response.body.$.id}}",
    }
    curl.stub { ["https://example.com/echo"] = { body = "{}" } }

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == 1
    end)

    assert.are.same("{{later.response.body.$.id}}", uploaded_body(sent[1]))
  end)

  -- @scenario specs/behaviours/http-request-variables.feature: A whole response body reference gives the full body text
  it("sends the whole response body text of the named request", function()
    dir = open_document {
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
    curl.stub {
      ["https://example.com/login"] = { body = '{"token": "abc"}' },
      ["https://example.com/later"] = { body = "{}" },
    }

    run_both()

    assert.are.same('{"token": "abc"}', uploaded_body(sent[2]))
  end)
end)
