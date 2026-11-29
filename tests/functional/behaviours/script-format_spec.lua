-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local kulala = require("kulala")

local h = require("test_helper")

-- Integration: the request runs from a real buffer and its response is read back from the real result buffer. curl is
-- the stubbed process (no network); each formatter is a real executable on this machine (jq, sed).

describe("Response body formatting by content type (integration)", function()
  local curl, system, snapshot, saved_contenttypes, shown

  local function headers(content_type)
    return "HTTP/1.1 200 OK\nContent-Type: " .. content_type .. "\n\n"
  end

  -- Runs one GET request from a new buffer, waits for it, and returns the text of the result buffer.
  local function run_get(url, content_type, body)
    curl.stub {
      [url] = { headers = headers(content_type), body = body },
    }
    h.create_buf(h.to_table("GET " .. url, true), "test.http")

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no >= 1 and vim.fn.bufnr(GLOBALS.UI_ID) > 0
    end)

    local buf = vim.fn.bufnr(GLOBALS.UI_ID)
    if buf < 0 then error("no result buffer: " .. vim.inspect { requests = curl.requests, shown = shown }) end
    return table.concat(h.get_buf_lines(buf), "\n")
  end

  before_each(function()
    snapshot = assert:snapshot()
    CONFIG.setup {
      global_keymaps = true,
      disable_news_popup = true,
      default_view = "body",
      ui = { show_request_summary = true },
    }
    saved_contenttypes = CONFIG.options.contenttypes
    CONFIG.options.contenttypes = vim.deepcopy(CONFIG.defaults.contenttypes)
    CONFIG.options.contenttypes["application/json"].formatter = { "jq", "." }

    shown = {}
    stub(vim, "print", function(message)
      table.insert(shown, tostring(message))
    end)

    curl = h.Curl.stub {
      ["*"] = { stats = '{ "response_code": 200 }' },
    }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    DB.data = nil
    DB.global_data.responses = {}
    DB.global_data.current_response_pos = 0
    CONFIG.options.contenttypes = saved_contenttypes
    snapshot:revert()
  end)

  -- @scenario specs/behaviours/script-format.feature: A JSON response body is shown formatted by its Content-Type tool set
  it("shows the compact JSON body pretty-printed over several lines", function()
    local text = run_get("https://api.example.com/json", "application/json", '{"a":1}')

    assert.is_truthy(text:find('{\n  "a": 1\n}', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A contenttypes key is matched against the response Content-Type value
  it("formats the XML body with the settings of the application/xml entry", function()
    CONFIG.options.contenttypes = {
      ["application/xml"] = { ft = "xml", formatter = { "sed", "s/></>\\n</g" } },
    }

    local text = run_get("https://api.example.com/xml", "application/xml; charset=utf-8", "<a><b>1</b></a>")

    assert.is_truthy(text:find("<a>\n<b>1</b>\n</a>", 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A string entry such as json reuses the settings of another type
  it("formats the body of a type whose entry names json with the json settings", function()
    CONFIG.options.contenttypes = {
      ["application/x-sample"] = "json",
      json = { ft = "json", formatter = { "jq", "." } },
    }

    local text = run_get("https://api.example.com/sample", "application/x-sample", '{"a":1}')

    assert.is_truthy(text:find('{\n  "a": 1\n}', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A contenttypes key is read as a regular expression
  it("formats an application/xml body with the entry whose key is application/(json|xml)", function()
    CONFIG.options.contenttypes = {
      ["application/(json|xml)"] = { ft = "json", formatter = { "jq", "." } },
    }

    local text = run_get("https://api.example.com/either", "application/xml", '{"a":1}')

    assert.is_truthy(text:find('{\n  "a": 1\n}', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: The graphql-response+json alias formats a response with that Content-Type
  it("formats a graphql-response+json body as JSON through the alias", function()
    local text = run_get("https://api.example.com/graphql", "application/graphql-response+json", '{"data":{"a":1}}')

    assert.is_truthy(text:find('{\n  "data": {\n    "a": 1\n  }\n}', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: When several contenttypes keys match, one of their settings formats the body
  it("formats the body with one of the two matching entries", function()
    CONFIG.options.contenttypes = {
      json = { ft = "json", formatter = { "sed", "s/^/first:/" } },
      ["application/json"] = { ft = "json", formatter = { "sed", "s/^/second:/" } },
    }

    local text = run_get("https://api.example.com/several", "application/json", '{"a":1}')

    local first = text:find("first:{", 1, true) ~= nil
    local second = text:find("second:{", 1, true) ~= nil
    assert.is_true(first ~= second, text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A missing formatter tool shows the body unchanged with no notice
  it("shows the compact body as received and shows no notice when the formatter is missing", function()
    CONFIG.options.contenttypes["application/json"].formatter = { "kulala-no-such-formatter-tool", "." }

    local text = run_get("https://api.example.com/missing", "application/json", '{"a":1}')

    assert.is_truthy(text:find('{"a":1}', 1, true), text)
    assert.is_same({}, shown, vim.inspect(shown))
  end)
end)
