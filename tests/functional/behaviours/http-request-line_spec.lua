-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local Cmd = require("kulala.cmd")
local DB = require("kulala.db")
local DOCUMENT = require("kulala.parser.document")
local h = require("test_helper")

-- Integration level: the buffer is real, the request file and the body temp file are real, and curl is the stubbed
-- process. The argv the plugin hands to the stub is the request the server would receive.
describe("HTTP request line (integration)", function()
  local curl, system, sent

  local function send()
    local finished = false
    DB.set_current_buffer() -- the document is the buffer the test just created
    Cmd.run_parser(nil, nil, function()
      finished = true
    end)
    vim.wait(3000, function()
      return finished
    end, 10)
    return sent
  end

  local function fixture(name)
    return table.concat(vim.fn.readfile(vim.fs.joinpath(vim.uv.cwd(), "tests/functional/fixtures", name)), "\n")
  end

  local function arg_after(cmd, flag)
    for i, item in ipairs(cmd) do
      if item == flag then return cmd[i + 1] end
    end
  end

  before_each(function()
    h.delete_all_bufs()
    curl = h.Curl.stub {
      ["*"] = {
        stats = fixture("stats.json"),
        headers = fixture("request_2_headers.txt"),
      },
    }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        sent = sys.args.cmd
        curl.request(sys)
      end,
    })
    sent = nil
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
  end)

  -- @scenario specs/behaviours/http-request-line.feature: Method and URL on the request line are sent as written
  it("sends the method and URL on the request line as written", function()
    local rows = {
      { "PUT https://api.example.com/users/7", "PUT", "https://api.example.com/users/7" },
      { "https://api.example.com/users/7", "GET", "https://api.example.com/users/7" },
    }

    for _, row in ipairs(rows) do
      h.create_buf({ row[1] }, "test.http")
      local cmd = send()
      assert.is_table(cmd, row[1])
      assert.equal(row[2], arg_after(cmd, "-X"), row[1])
      assert.equal(row[3], cmd[#cmd], row[1])
      h.delete_all_bufs()
    end
  end)

  -- @scenario specs/behaviours/http-request-line.feature: The HTTP version on the request line sets the protocol used
  it("sends the request over the protocol the request line names", function()
    local rows = {
      { "1.1", "--http1.1" },
      { "2", "--http2" },
    }

    for _, row in ipairs(rows) do
      h.create_buf({ "GET https://api.example.com/status HTTP/" .. row[1] }, "test.http")
      local cmd = send()
      assert.is_table(cmd, row[1])
      assert.is_true(vim.tbl_contains(cmd, row[2]), row[2])
      h.delete_all_bufs()
    end
  end)

  -- @scenario specs/behaviours/http-request-line.feature: The HTTP/3 version on the request line sets the protocol used
  it("sends the request over HTTP/3 when the request line names HTTP/3", function()
    h.create_buf({ "GET https://api.example.com/status HTTP/3" }, "test.http")
    local cmd = send()
    assert.is_table(cmd)
    assert.is_true(vim.tbl_contains(cmd, "--http3"), "--http3")
    h.delete_all_bufs()
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A URL without a scheme or an IPv6 host is accepted
  it("accepts a URL without a scheme or an IPv6 host", function()
    h.create_buf({ "GET api.example.com/status" }, "test.http")
    local cmd = send()
    assert.equal("GET", arg_after(cmd, "-X"))
    assert.equal("api.example.com/status", cmd[#cmd])
    h.delete_all_bufs()

    h.create_buf({ "GET [::1]:8080/status" }, "test.http")
    cmd = send()
    assert.equal("GET", arg_after(cmd, "-X"))
    assert.equal("[::1]:8080/status", cmd[#cmd])
    h.delete_all_bufs()
  end)

  -- @scenario specs/behaviours/http-request-line.feature: An asterisk target is sent with the Host header that names the server
  it("sends an asterisk target with the Host header", function()
    h.create_buf({ "OPTIONS * HTTP/1.1", "Host: api.example.com" }, "test.http")
    local cmd = send()
    assert.equal("OPTIONS", arg_after(cmd, "-X"))
    assert.equal("*", arg_after(cmd, "--request-target"))
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A lowercase method word is read as part of the URL
  it("reads a lowercase method word as part of the URL", function()
    h.create_buf({ "get https://api.example.com/status" }, "test.http")
    local requests = DOCUMENT.get_document()

    assert.is_table(requests)
    assert.equal("GET", requests[1].method)
    assert.equal("get https://api.example.com/status", requests[1].url)

    local Inspect = require("kulala.parser.inspect")
    assert.equal("GET get%20https://api.example.com/status", Inspect.get_contents()[1])
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A ### line names the request that follows it
  it("names the request after the ### line that precedes it", function()
    local rows = {
      { "### Fetch the status", "Fetch the status" },
      { "###", "GET https://api.example.com/status" },
    }

    for _, row in ipairs(rows) do
      h.create_buf({ row[1], "GET https://api.example.com/status" }, "test.http")
      local requests = DOCUMENT.get_document()
      assert.is_table(requests)
      assert.equal(row[2], requests[1].name, row[1])
      h.delete_all_bufs()
    end
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A name comment sets the name that run and references use
  it("names the request after its name comment", function()
    h.create_buf({ "# @name login", "POST https://api.example.com/login" }, "test.http")
    local requests = DOCUMENT.get_document()

    assert.is_table(requests)
    assert.equal("login", requests[1].name)
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A visual selection sends only the chosen request lines
  it("sends only the request lines that are visually selected", function()
    local rows = {
      { "test.http", "http" },
      { "notes.md", "markdown" },
    }

    for _, row in ipairs(rows) do
      h.create_buf({
        "GET https://api.example.com/one",
        "",
        "GET https://api.example.com/two",
      }, row[1])
      vim.bo.filetype = row[2]
      vim.cmd("normal! 3GV")

      send()
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)

      assert.equal(1, curl.requests_no, row[2])
      assert.same({ "https://api.example.com/two" }, curl.requests, row[2])
      curl.reset()
      curl.url_mappings = {}
      h.delete_all_bufs()
    end
  end)

  -- @scenario specs/behaviours/http-request-line.feature: Comment lines are dropped above the body and kept inside it
  it("drops the comment above the body and sends the body lines", function()
    h.create_buf({
      "POST https://api.example.com/notes",
      "Content-Type: text/plain",
      "# draft note",
      "",
      "first",
      "// keep this",
      "last",
    }, "test.http")

    local cmd = send()
    local lines = vim.fn.readfile(arg_after(cmd, "--data-binary"):sub(2))

    assert.are.same({ "first", "// keep this", "last" }, lines)
    assert.is_nil(table.concat(lines, "\n"):find("draft note", 1, true))
  end)
end)
