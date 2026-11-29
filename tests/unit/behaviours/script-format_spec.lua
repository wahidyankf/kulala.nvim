-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local UI = require("kulala.ui")

-- Hermetic: the formatter tools are the only process boundary, and each one is a double of vim.system that answers with
-- the text the test chooses. The response is shown through the real ui code into a real scratch buffer, so the spec
-- asserts the body the user sees. The clock and the news popup are kept out of the display by configuration.
describe("Response body formatting by content type", function()
  local snapshot, saved_options, ran, replies, available, notices

  local function headers(content_type)
    return "HTTP/1.1 200 OK\nContent-Type: " .. content_type .. "\n\n"
  end

  local function answer(tool, reply)
    replies[tool] = reply
  end

  local function fake_system(cmd, opts, on_exit)
    table.insert(ran, cmd)
    local reply = replies[cmd[1]] or {}
    if type(reply) == "function" then reply = reply(cmd, opts.stdin) end
    local done = { code = reply.code or 0, signal = 0, stdout = reply.stdout or "", stderr = reply.stderr or "" }
    if on_exit then on_exit(done) end
    return {
      wait = function()
        return done
      end,
    }
  end

  -- Puts the responses into the history, shows the last one as the body, and returns what the buffer shows.
  local function show(responses)
    DB.global_data.responses = responses
    DB.global_data.current_response_pos = #responses
    UI.show_body()
    local buf = vim.fn.bufnr(GLOBALS.UI_ID)
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  end

  local function tools_run()
    return vim
      .iter(ran)
      :map(function(cmd)
        return cmd[1]
      end)
      :totable()
  end

  before_each(function()
    snapshot = assert:snapshot()
    saved_options = CONFIG.options
    CONFIG.options = vim.deepcopy(CONFIG.defaults)
    CONFIG.options.ui.show_request_summary = false
    CONFIG.options.disable_news_popup = true
    CONFIG.options.contenttypes["application/json"].formatter = { "jq", "." }

    ran, replies, notices = {}, {}, {}
    available = { jq = true, xmllint = true }

    stub(vim, "print", function(message)
      table.insert(notices, tostring(message))
    end)
    stub(vim.fn, "executable", function(name)
      return available[name] and 1 or 0
    end)
    stub(vim, "system", fake_system)
  end)

  after_each(function()
    local buf = vim.fn.bufnr(GLOBALS.UI_ID)
    if buf > 0 then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    DB.global_data.responses = {}
    DB.global_data.previous_response_pos = 0
    DB.global_data.current_response_pos = 0
    CONFIG.options = saved_options
    snapshot:revert()
  end)

  -- @scenario specs/behaviours/script-format.feature: A JSON response body is shown formatted by its Content-Type tool set
  it("shows the compact JSON body as the jq output over several lines", function()
    answer("jq", { stdout = '{\n  "a": 1\n}\n' })

    local text = show { { body = '{"a":1}', headers = headers("application/json") } }

    assert.is_same({ "jq" }, tools_run())
    assert.is_truthy(text:find('{\n  "a": 1\n}', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A contenttypes key is matched against the response Content-Type value
  it("formats an XML body with the settings of the application/xml entry, ignoring the charset", function()
    CONFIG.options.contenttypes = {
      ["application/xml"] = { ft = "xml", formatter = { "xmllint", "--format", "-" } },
    }
    answer("xmllint", { stdout = "<a>\n  <b>1</b>\n</a>\n" })

    local text = show {
      { body = "<a><b>1</b></a>", headers = headers("application/xml; charset=utf-8") },
    }

    assert.is_same({ "xmllint" }, tools_run())
    assert.is_truthy(text:find("<a>\n  <b>1</b>\n</a>", 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A string entry such as json reuses the settings of another type
  it("formats a body of a type whose entry names the json entry with the json settings", function()
    CONFIG.options.contenttypes = {
      ["application/x-sample"] = "json",
      json = { ft = "json", formatter = { "jq", "." } },
    }
    answer("jq", { stdout = '{\n  "a": 1\n}\n' })

    local text = show { { body = '{"a":1}', headers = headers("application/x-sample") } }

    assert.is_same({ "jq" }, tools_run())
    assert.is_truthy(text:find('{\n  "a": 1\n}', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A contenttypes key is read as a regular expression
  it("formats an application/xml body with the entry whose key is application/(json|xml)", function()
    CONFIG.options.contenttypes = {
      ["application/(json|xml)"] = { ft = "json", formatter = { "jq", "." } },
    }
    answer("jq", { stdout = '{\n  "a": 1\n}\n' })

    local text = show { { body = '{"a":1}', headers = headers("application/xml") } }

    assert.is_same({ "jq" }, tools_run())
    assert.is_truthy(text:find('{\n  "a": 1\n}', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: The graphql-response+json alias formats a response with that Content-Type
  it("formats a graphql-response+json body as JSON through the alias of application/json", function()
    answer("jq", { stdout = '{\n  "data": {\n    "a": 1\n  }\n}\n' })

    local text = show {
      { body = '{"data":{"a":1}}', headers = headers("application/graphql-response+json") },
    }

    assert.is_same({ "jq" }, tools_run())
    assert.is_truthy(text:find('{\n  "data": {', 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: When several contenttypes keys match, one of their settings formats the body
  it("formats the body with one of the two matching entries, not both", function()
    CONFIG.options.contenttypes = {
      json = { ft = "json", formatter = { "fmt-a" } },
      ["application/json"] = { ft = "json", formatter = { "fmt-b" } },
    }
    available["fmt-a"], available["fmt-b"] = true, true
    answer("fmt-a", { stdout = "A-FORMATTED\n" })
    answer("fmt-b", { stdout = "B-FORMATTED\n" })

    local text = show { { body = '{"a":1}', headers = headers("application/json") } }

    local used = tools_run()
    assert.equal(1, #used, vim.inspect(used))
    assert.is_truthy(text:find("A-FORMATTED", 1, true) or text:find("B-FORMATTED", 1, true), text)
  end)

  -- @scenario specs/behaviours/script-format.feature: A missing formatter tool shows the body unchanged with no notice
  it("shows the compact body as received and shows no notice when jq is not installed", function()
    available.jq = false

    local text = show { { body = '{"a":1}', headers = headers("application/json") } }

    assert.is_same({}, tools_run())
    assert.is_truthy(text:find('{"a":1}', 1, true), text)
    assert.is_same({}, notices)
  end)
end)
