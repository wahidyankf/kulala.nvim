-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local kulala = require("kulala")

local h = require("test_helper")

-- Integration: each document is a real buffer, its requests run in order through the real command queue, and curl is
-- the stubbed process (no network). Directives run real processes on this machine (sh, jq), and the values they set are
-- checked in the URL of the next request, which the plugin replaces from its environment and earlier responses.

describe("jq filters and values captured from responses (integration)", function()
  local curl, system, snapshot, saved_contenttypes, shown, written

  local function headers(content_type, extra)
    return "HTTP/1.1 200 OK\n" .. (extra or "") .. "Content-Type: " .. content_type .. "\n\n"
  end

  -- Writes the document into a real buffer, runs every request in it, and waits until the expected number has been sent.
  local function run_document(lines, expected)
    h.create_buf(lines, "test.http")
    kulala.run_all()
    system:wait(3000, function()
      return curl.requests_no >= expected and vim.fn.bufnr(GLOBALS.UI_ID) > 0
    end)
    local buf = vim.fn.bufnr(GLOBALS.UI_ID)
    if buf < 0 then error("no result buffer: " .. vim.inspect { requests = curl.requests, shown = shown }) end
    return buf
  end

  local function ui_text(buf)
    return table.concat(h.get_buf_lines(buf), "\n")
  end

  -- A failure from a process exit is logged from a fast event, where the logger writes with io.write, so both are read.
  local function logged(fragment)
    ---@param message string
    return vim.iter(shown):any(function(message)
      return message:find(fragment, 1, true) ~= nil
    end) or table.concat(written, "\n"):find(fragment, 1, true) ~= nil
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
    written = {}
    stub(io, "write", function(...)
      table.insert(written, table.concat { ... })
    end)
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

  -- @scenario specs/behaviours/script-filter-env.feature: Pressing F opens a JQ Filter line and Enter applies the typed filter
  it("opens a JQ Filter line on F and shows the filtered value after Enter", function()
    curl.stub {
      ["https://api.example.com/user"] = {
        headers = headers("application/json"),
        body = '{"name":"Ada","age":36}',
      },
    }

    local buf = run_document(h.to_table("GET https://api.example.com/user", true), 1)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_feedkeys("F", "x", false)
    assert.equal("JQ Filter: ", vim.api.nvim_buf_get_lines(buf, 4, 5, false)[1])

    vim.api.nvim_buf_set_lines(buf, 4, 5, false, { "JQ Filter: .name" })
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    vim.api.nvim_feedkeys("\r", "x", false)

    assert.is_truthy(ui_text(buf):find('"Ada"', 1, true), ui_text(buf))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A jq error logs Failed to filter with jq and keeps the body
  it("logs Failed to filter with jq and keeps the body when the filter does not parse", function()
    curl.stub {
      ["https://api.example.com/err"] = { headers = headers("application/json"), body = '{"a":1}' },
    }

    local buf = run_document(
      h.to_table(
        [[
        # @jq .[
        GET https://api.example.com/err
      ]],
        true
      ),
      1
    )

    assert.is_true(logged("Failed to filter with jq"), vim.inspect(shown))
    assert.is_truthy(ui_text(buf):find('"a": 1', 1, true), ui_text(buf))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A jq filter on a non-JSON body logs a jq error instead of skipping silently
  it("logs the jq parse error for a plain text body", function()
    curl.stub {
      ["https://api.example.com/plain"] = { headers = headers("text/plain"), body = "hello" },
    }

    run_document(
      h.to_table(
        [[
        # @jq .name
        GET https://api.example.com/plain
      ]],
        true
      ),
      1
    )

    assert.is_true(logged("Failed to filter with jq"), vim.inspect(shown))
    assert.is_true(logged("parse error"), vim.inspect(shown))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The env-stdin-cmd directive sets a variable from the command output
  it("sets UPPER from the upper-cased body for the next request URL", function()
    curl.stub {
      ["https://api.example.com/abc"] = { headers = headers("text/plain"), body = "abc" },
      ["https://api.example.com/upper/ABC"] = { headers = headers("text/plain"), body = "ok" },
    }

    run_document(
      h.to_table(
        [[
        # @env-stdin-cmd UPPER tr a-z A-Z
        GET https://api.example.com/abc

        ###

        GET https://api.example.com/upper/{{UPPER}}
      ]],
        true
      ),
      2
    )

    assert.equal("https://api.example.com/upper/ABC", curl.requests[2])
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A failed env-stdin-cmd still sets the variable from what its command printed
  it("sets PART from the partial output of a command that exits with an error", function()
    curl.stub {
      ["https://api.example.com/first"] = { headers = headers("text/plain"), body = "abc" },
      ["https://api.example.com/part/partial"] = { headers = headers("text/plain"), body = "ok" },
    }

    run_document(
      h.to_table(
        [[
        # @env-stdin-cmd PART sh -c 'echo partial; exit 1'
        GET https://api.example.com/first

        ###

        GET https://api.example.com/part/{{PART}}
      ]],
        true
      ),
      2
    )

    assert.equal("https://api.example.com/part/partial", curl.requests[2])
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The stdin-cmd directive runs a command on the body and discards its output
  it("writes the body to a real file through the command and leaves the body unchanged", function()
    local path = vim.fn.tempname()
    curl.stub {
      ["https://api.example.com/text"] = { headers = headers("text/plain"), body = "the body text" },
    }

    local buf = run_document(h.to_table("# @stdin-cmd cat > " .. path .. "\nGET https://api.example.com/text", true), 1)

    assert.equal("the body text", table.concat(vim.fn.readfile(path, "b"), "\n"))
    assert.is_truthy(ui_text(buf):find("the body text", 1, true), ui_text(buf))
    vim.fn.delete(path)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The env-json-key directive sets a variable from a JSON response value
  it("sets TOKEN from data.token for the next request URL", function()
    curl.stub {
      ["https://api.example.com/login"] = { headers = headers("application/json"), body = '{"data":{"token":"t1"}}' },
      ["https://api.example.com/auth/t1"] = { headers = headers("text/plain"), body = "ok" },
    }

    run_document(
      h.to_table(
        [[
        # @env-json-key TOKEN data.token
        GET https://api.example.com/login

        ###

        GET https://api.example.com/auth/{{TOKEN}}
      ]],
        true
      ),
      2
    )

    assert.equal("https://api.example.com/auth/t1", curl.requests[2])
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: Bad JSON for env-json-key logs JSON parsing failed
  it("logs JSON parsing failed when the response body is not JSON", function()
    curl.stub {
      ["https://api.example.com/notjson"] = { headers = headers("text/plain"), body = "not json" },
    }

    run_document(
      h.to_table(
        [[
        # @env-json-key TOKEN data.token
        GET https://api.example.com/notjson
      ]],
        true
      ),
      1
    )

    assert.is_true(logged("JSON parsing failed"), vim.inspect(shown))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The env-header-key directive sets a variable from a response header
  it("sets SESSION from the X-Session header for the next request URL", function()
    curl.stub {
      ["https://api.example.com/start"] = { headers = headers("text/plain", "X-Session: s9\n"), body = "ok" },
      ["https://api.example.com/session/s9"] = { headers = headers("text/plain"), body = "ok" },
    }

    run_document(
      h.to_table(
        [[
        # @env-header-key SESSION X-Session
        GET https://api.example.com/start

        ###

        GET https://api.example.com/session/{{SESSION}}
      ]],
        true
      ),
      2
    )

    assert.equal("https://api.example.com/session/s9", curl.requests[2])
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A missing header for env-header-key logs Header not found
  it("logs Header not found when the response has no X-Session header", function()
    curl.stub {
      ["https://api.example.com/nohdr"] = { headers = headers("text/plain"), body = "ok" },
    }

    run_document(
      h.to_table(
        [[
        # @env-header-key SESSION X-Session
        GET https://api.example.com/nohdr
      ]],
        true
      ),
      1
    )

    assert.is_true(logged("Header not found"), vim.inspect(shown))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A response header reference reads a header of a named earlier response
  it("replaces a login response header reference in the URL of a later request", function()
    curl.stub {
      ["https://api.example.com/login"] = { headers = headers("text/plain", "X-Id: 5\n"), body = "ok" },
      ["https://api.example.com/users/5"] = { headers = headers("text/plain"), body = "ok" },
    }

    run_document(
      h.to_table(
        [[
        # @name login
        GET https://api.example.com/login

        ###

        GET https://api.example.com/users/{{login.response.headers.X-Id}}
      ]],
        true
      ),
      2
    )

    assert.equal("https://api.example.com/users/5", curl.requests[2])
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A cookie reference reads a cookie of a named earlier response
  it("replaces a cookie reference in the URL of a later request with the cookie value", function()
    curl.stub {
      ["https://api.example.com/login"] = {
        cookies = "api.example.com\tFALSE\t/\tFALSE\t0\tsession\tabc\n",
        body = "ok",
      },
      ["https://api.example.com/users/abc"] = { headers = headers("text/plain"), body = "ok" },
    }

    run_document(
      h.to_table(
        [[
        # @name login
        GET https://api.example.com/login

        ###

        GET https://api.example.com/users/{{login.response.cookies.session.value}}
      ]],
        true
      ),
      2
    )

    assert.equal("https://api.example.com/users/abc", curl.requests[2])
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: Header names in response references ignore letter case
  it("replaces a lower-case header reference in the URL of a later request", function()
    curl.stub {
      ["https://api.example.com/login"] = { headers = headers("text/plain", "X-Id: 5\n"), body = "ok" },
      ["https://api.example.com/users/5"] = { headers = headers("text/plain"), body = "ok" },
    }

    run_document(
      h.to_table(
        [[
        # @name login
        GET https://api.example.com/login

        ###

        GET https://api.example.com/users/{{login.response.headers.x-id}}
      ]],
        true
      ),
      2
    )

    assert.equal("https://api.example.com/users/5", curl.requests[2])
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A body reference reads a value from a named response JSON body
  it("replaces a login response body reference in the URL of a later request", function()
    curl.stub {
      ["https://api.example.com/login"] = { headers = headers("application/json"), body = '{"user":{"name":"Ada"}}' },
      ["https://api.example.com/hello/Ada"] = { headers = headers("text/plain"), body = "ok" },
    }

    run_document(
      h.to_table(
        [[
        # @name login
        GET https://api.example.com/login

        ###

        GET https://api.example.com/hello/{{login.response.body.$.user.name}}
      ]],
        true
      ),
      2
    )

    assert.equal("https://api.example.com/hello/Ada", curl.requests[2])
  end)
end)
