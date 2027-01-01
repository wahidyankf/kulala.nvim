-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT = require("kulala.parser.document")
local EXT = require("kulala.external_processing")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local INT = require("kulala.internal_processing")
local REQUEST = require("kulala.parser.request")
local REQUEST_VARS = require("kulala.parser.request_variables")
local UI = require("kulala.ui")
local stored_response = require("test_helper.fixtures").stored_response

-- Hermetic: the process boundary is the shell and jq tools, each a double of vim.system that answers with the text the
-- test chooses. Files the plugin reads are an in-memory table behind the fs wrappers, and the messages the user sees are
-- captured from vim.print. The response, environment and request code is the real code.
describe("jq filters and values captured from responses", function()
  local snapshot, saved_options, ran, stdins, replies, available, notices, files

  local function fake_system(cmd, opts, on_exit)
    table.insert(ran, cmd)
    table.insert(stdins, opts.stdin)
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

  local function env_value(name)
    return DB.find_unique("env")[name]
  end

  -- The URL of the first request of the document, after its variables are replaced.
  local function url_of(text)
    local requests = DOCUMENT.get_document(vim.split(text, "\n"), "/work/api/req.http")
    return REQUEST.parse(requests).url
  end

  local function logged(fragment)
    ---@param message string
    return vim.iter(notices):any(function(message)
      return message:find(fragment, 1, true) ~= nil
    end)
  end

  before_each(function()
    snapshot = assert:snapshot()
    saved_options = CONFIG.options
    CONFIG.options = vim.deepcopy(CONFIG.defaults)
    CONFIG.options.ui.show_request_summary = false
    CONFIG.options.disable_news_popup = true

    ran, stdins, replies, notices, files = {}, {}, {}, {}, {}
    available = { jq = true, sh = true }

    stub(vim, "print", function(message)
      table.insert(notices, tostring(message))
    end)
    stub(vim.fn, "executable", function(name)
      return available[name] and 1 or 0
    end)
    stub(vim, "system", fake_system)
    stub(FS, "read_file", function(path)
      return files[path]
    end)
    stub(FS, "file_exists", function(path)
      return files[path] ~= nil
    end)
    stub(FS, "write_file", function(path, content)
      files[path] = content
      return true
    end)
    stub(FS, "find_file_in_parent_dirs", function()
      return nil
    end)
    stub(FS, "find_files_in_parent_dirs", function()
      return {}
    end)
    stub(FS, "get_current_buffer_dir", function()
      return "/work/api"
    end)
    stub(FS, "get_global_scripts_variables", function() end)
    stub(FS, "get_request_scripts_variables", function() end)
  end)

  after_each(function()
    UI.close_kulala_buffer() -- a result window left open would keep its options in the specs that run later
    DB.data = nil
    DB.global_data.responses = {}
    DB.global_data.current_response_pos = 0
    CONFIG.options = saved_options
    snapshot:revert()
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: Pressing F opens a JQ Filter line and Enter applies the typed filter
  it("opens the JQ Filter line on F and shows the filtered value after Enter", function()
    CONFIG.options.ui.show_request_summary = true
    stub(vim.fn, "strftime", function()
      return "2026-01-01 00:00:00"
    end)
    replies.jq = function(cmd)
      if cmd[2] == "." then return { stdout = '{\n  "name": "Ada",\n  "age": 36\n}\n' } end
      return { stdout = '"Ada"\n' }
    end
    DB.global_data.responses = {
      stored_response {
        body = '{"name":"Ada","age":36}',
        body_raw = '{"name":"Ada","age":36}',
        json = { name = "Ada", age = 36 },
        headers = "HTTP/1.1 200 OK\nContent-Type: application/json\n\n",
        method = "GET",
        url = "https://api.example.com/user",
        code = 200,
        response_code = 200,
        duration = 1,
        time = 0,
        assert_status = true,
        buf_name = "api.http",
        line = 1,
        name = "user",
      },
    }
    DB.global_data.current_response_pos = 1
    UI.show_body()

    local buf = vim.fn.bufnr(GLOBALS.UI_ID)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_feedkeys("F", "x", false)
    assert.equal("JQ Filter: ", vim.api.nvim_buf_get_lines(buf, 4, 5, false)[1])

    vim.api.nvim_buf_set_lines(buf, 4, 5, false, { "JQ Filter: .name" })
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    vim.api.nvim_feedkeys("\r", "x", false)

    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    assert.is_truthy(text:find('"Ada"', 1, true), text)
    assert.equal(".name", DB.global_data.responses[1].filter)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The jq directive replaces the response body with the filter output
  it("replaces the body with the array that the filter prints", function()
    replies.jq = { stdout = "[\n  1,\n  2\n]\n" }
    local response = { body_raw = '{"items":[1,2]}', body = '{"items":[1,2]}', json = { items = { 1, 2 } } }

    EXT.jq(".items", response)

    assert.is_same({ "jq", ".items" }, ran[1])
    assert.equal('{"items":[1,2]}', stdins[1])
    assert.equal("[\n  1,\n  2\n]\n", response.body)
    assert.equal(".items", response.filter)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A jq error logs Failed to filter with jq and keeps the body
  it("logs Failed to filter with jq and keeps the body when the filter does not parse", function()
    replies.jq = { code = 3, stderr = "jq: error: syntax error, unexpected end of file\n" }
    local response = { body_raw = '{"a":1}', body = '{"a":1}', json = { a = 1 } }

    EXT.jq(".[", response)

    assert.is_true(logged("Failed to filter with jq"), vim.inspect(notices))
    assert.equal('{"a":1}', response.body)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A jq filter on a non-JSON body logs a jq error instead of skipping silently
  it("logs the jq error for a plain text body and does not skip the filter", function()
    replies.jq = { code = 2, stderr = "jq: error (at <stdin>:1): Invalid literal at line 1, column 6\n" }
    local response = { body_raw = "hello", body = "hello", json = {} }

    EXT.jq(".name", response)

    assert.equal("jq", ran[1][1])
    assert.is_true(logged("jq: error"), vim.inspect(notices))
    assert.equal("hello", response.body)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The env-stdin-cmd directive sets a variable from the command output
  it("sets UPPER to the command output, which is the body upper-cased", function()
    replies.sh = function(_, stdin)
      return { stdout = stdin:upper() .. "\n" }
    end

    EXT.env_stdin_cmd("UPPER tr a-z A-Z", { body = "abc" })

    assert.is_same({ "sh", "-c" }, { ran[1][1], ran[1][2] })
    assert.equal("tr a-z A-Z", vim.trim(ran[1][3]))
    assert.equal("ABC", env_value("UPPER"))
    assert.equal("https://api.example.com/ABC", url_of("GET https://api.example.com/{{UPPER}}"))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A failed env-stdin-cmd still sets the variable from what its command printed
  it("sets PART to the partial output of a command that exits with an error", function()
    replies.sh = { code = 1, stdout = "partial\n", stderr = "boom\n" }

    EXT.env_stdin_cmd("PART sh -c 'echo partial; exit 1'", { body = "abc" })

    assert.equal("partial", env_value("PART"))
    assert.equal("https://api.example.com/partial", url_of("GET https://api.example.com/{{PART}}"))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The stdin-cmd directive runs a command on the body and discards its output
  it("passes the body to the command as its input and leaves the body unchanged", function()
    replies.sh = { stdout = "ignored output\n" }
    local response = { body = "the body text" }

    EXT.stdin_cmd("cat > /var/tmp/unit-stdin-cmd.txt", response)

    assert.equal("the body text", stdins[1])
    assert.equal("the body text", response.body)
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The env-json-key directive sets a variable from a JSON response value
  it("sets TOKEN to the nested data.token value of the JSON body", function()
    INT.env_json_key("TOKEN data.token", { body = '{"data":{"token":"t1"}}' })

    assert.equal("t1", env_value("TOKEN"))
    assert.equal("https://api.example.com/t1", url_of("GET https://api.example.com/{{TOKEN}}"))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: Bad JSON for env-json-key logs JSON parsing failed
  it("logs JSON parsing failed and sets no variable when the body is not JSON", function()
    INT.env_json_key("TOKEN data.token", { body = "not json" })

    assert.is_true(logged("JSON parsing failed"), vim.inspect(notices))
    assert.is_nil(env_value("TOKEN"))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: The env-header-key directive sets a variable from a response header
  it("sets SESSION to the X-Session header of the response", function()
    files[GLOBALS.HEADERS_FILE] = "HTTP/1.1 200 OK\nX-Session: s9\n\n"

    INT.env_header_key("SESSION X-Session")

    assert.equal("s9", env_value("SESSION"))
    assert.equal("https://api.example.com/s9", url_of("GET https://api.example.com/{{SESSION}}"))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A missing header for env-header-key logs Header not found
  it("logs Header not found and sets no variable when the response has no X-Session header", function()
    files[GLOBALS.HEADERS_FILE] = "HTTP/1.1 200 OK\nContent-Type: text/plain\n\n"

    INT.env_header_key("SESSION X-Session")

    assert.is_true(logged("Header not found"), vim.inspect(notices))
    assert.is_nil(env_value("SESSION"))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A response header reference reads a header of a named earlier response
  it("reads the X-Id header of the login response", function()
    DB.global_data.responses = { stored_response { name = "login", headers_tbl = { ["X-Id"] = { "5" } } } }

    assert.equal("5", REQUEST_VARS.parse("login.response.headers.X-Id"))
    assert.equal("https://api.example.com/5", url_of("GET https://api.example.com/{{login.response.headers.X-Id}}"))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A cookie reference reads a cookie of a named earlier response
  it("reads the session cookie value of the login response", function()
    DB.global_data.responses = { stored_response { name = "login", cookies = { session = { value = "abc" } } } }

    assert.equal("abc", REQUEST_VARS.parse("login.response.cookies.session.value"))
    assert.equal(
      "https://api.example.com/abc",
      url_of("GET https://api.example.com/{{login.response.cookies.session.value}}")
    )
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: Header names in response references ignore letter case
  it("reads the X-Id header of the login response when the reference is in lower case", function()
    DB.global_data.responses = { stored_response { name = "login", headers_tbl = { ["X-Id"] = { "5" } } } }

    assert.equal("5", REQUEST_VARS.parse("login.response.headers.x-id"))
  end)

  -- @scenario specs/behaviours/script-filter-env.feature: A body reference reads a value from a named response JSON body
  it("reads the user name from the login response JSON body", function()
    DB.global_data.responses = {
      stored_response {
        name = "login",
        body = '{"user":{"name":"Ada"}}',
        json = { user = { name = "Ada" } }, -- what the plugin parses from the body when it stores the response
        headers_tbl = { ["Content-Type"] = { "application/json" } },
      },
    }

    assert.equal("Ada", REQUEST_VARS.parse("login.response.body.$.user.name"))
    assert.equal(
      "https://api.example.com/Ada",
      url_of("GET https://api.example.com/{{login.response.body.$.user.name}}")
    )
  end)
end)
