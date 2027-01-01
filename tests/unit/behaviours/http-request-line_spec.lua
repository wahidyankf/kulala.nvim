-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT = require("kulala.parser.document")
local ENV = require("kulala.parser.env")
local FS = require("kulala.utils.fs")
local PARSER = require("kulala.parser.request")

-- Lines are parsed as the plugin parses a buffer. The curl command list is the process boundary: it is what the
-- plugin hands to curl, so each assertion reads the request as the server would receive it.
-- The request file and the environment file are doubles, so nothing reaches the file system.
local function parse_lines(lines)
  local requests = DOCUMENT.get_document(lines, "api.http")
  return (assert(PARSER.parse(requests, requests and requests[1])))
end

local function arg_after(cmd, flag)
  for i, item in ipairs(cmd) do
    if item == flag then return cmd[i + 1] end
  end
end

describe("HTTP request line", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    stub(ENV, "get_env", {})
    stub(FS, "write_file", true)
  end)

  after_each(function()
    snapshot:revert()
    CONFIG.options.urlencode = "always"
  end)

  -- @scenario specs/behaviours/http-request-line.feature: Method and URL on the request line are sent as written
  it("sends the method and URL on the request line as written", function()
    local rows = {
      { "PUT https://api.example.com/users/7", "PUT", "https://api.example.com/users/7" },
      { "https://api.example.com/users/7", "GET", "https://api.example.com/users/7" },
    }

    for _, row in ipairs(rows) do
      local request = parse_lines { row[1] }
      assert.is_table(request, row[1])
      assert.equal(row[2], arg_after(request.cmd, "-X"), row[1])
      assert.equal(row[3], request.cmd[#request.cmd], row[1])
    end
  end)

  -- @scenario specs/behaviours/http-request-line.feature: The HTTP version on the request line sets the protocol used
  it("sends the request over the protocol the request line names", function()
    local rows = {
      { "1.1", "--http1.1" },
      { "2", "--http2" },
    }

    for _, row in ipairs(rows) do
      local request = parse_lines { "GET https://api.example.com/status HTTP/" .. row[1] }
      assert.is_table(request, row[1])
      assert.equal(row[1], request.http_version)
      assert.is_true(vim.tbl_contains(request.cmd, row[2]), row[2])
    end
  end)

  -- @scenario specs/behaviours/http-request-line.feature: The HTTP/3 version on the request line sets the protocol used
  it("sends the request over HTTP/3 when the request line names HTTP/3", function()
    local request = parse_lines { "GET https://api.example.com/status HTTP/3" }

    assert.is_table(request)
    assert.equal("3", request.http_version)
    assert.is_true(vim.tbl_contains(request.cmd, "--http3"), "--http3")
  end)

  -- @scenario specs/behaviours/http-request-line.feature: Origin-form URL takes its host from the Host header
  it("takes the host of an origin-form URL from the Host header", function()
    local request = parse_lines { "GET /status", "Host: api.example.com" }

    assert.is_table(request)
    assert.equal("GET", arg_after(request.cmd, "-X"))
    assert.equal("api.example.com/status", request.cmd[#request.cmd])
    assert.is_true(vim.tbl_contains(request.cmd, "Host:api.example.com"))
  end)

  -- @scenario specs/behaviours/http-request-line.feature: Split URL lines are joined into one URL
  it("joins the split URL lines into one URL", function()
    local request = parse_lines { "GET https://api.example.com", "/users", "?page=2" }

    assert.is_table(request)
    assert.equal("GET", arg_after(request.cmd, "-X"))
    assert.equal("https://api.example.com/users?page=2", request.cmd[#request.cmd])
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A URL without a scheme or an IPv6 host is accepted
  it("accepts a URL without a scheme or an IPv6 host", function()
    local request = parse_lines { "GET api.example.com/status" }
    assert.is_table(request)
    assert.equal("GET", arg_after(request.cmd, "-X"))
    assert.equal("api.example.com/status", request.cmd[#request.cmd])

    request = parse_lines { "GET [::1]:8080/status" }
    assert.is_table(request)
    assert.equal("GET", arg_after(request.cmd, "-X"))
    assert.equal("[::1]:8080/status", request.cmd[#request.cmd])
  end)

  -- @scenario specs/behaviours/http-request-line.feature: An asterisk target is sent with the Host header that names the server
  it("sends an asterisk target with the Host header", function()
    local request = parse_lines { "OPTIONS * HTTP/1.1", "Host: api.example.com" }
    assert.is_table(request)
    assert.equal("OPTIONS", arg_after(request.cmd, "-X"))
    assert.equal("*", arg_after(request.cmd, "--request-target"))
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A lowercase method word is read as part of the URL
  it("reads a lowercase method word as part of the URL", function()
    local requests = assert(DOCUMENT.get_document({ "get https://api.example.com/status" }, "api.http"))

    assert.is_table(requests)
    assert.equal("GET", requests[1].method)
    assert.equal("get https://api.example.com/status", requests[1].url)

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "get https://api.example.com/status" })
    vim.api.nvim_set_current_buf(buf)
    DB.set_current_buffer(buf)
    local contents = require("kulala.parser.inspect").get_contents()
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.equal("GET get%20https://api.example.com/status", contents[1])
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A ### line names the request that follows it
  it("names the request after the ### line that precedes it", function()
    local rows = {
      { "### Fetch the status", "Fetch the status" },
      { "###", "GET https://api.example.com/status" },
    }

    for _, row in ipairs(rows) do
      local requests = assert(DOCUMENT.get_document({ row[1], "GET https://api.example.com/status" }, "api.http"))
      assert.is_table(requests)
      assert.equal(row[2], requests[1].name, row[1])
    end
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A name comment sets the name that run and references use
  it("names the request after its name comment", function()
    local requests =
      assert(DOCUMENT.get_document({ "# @name login", "POST https://api.example.com/login" }, "api.http"))

    assert.is_table(requests)
    assert.equal("login", requests[1].name)
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A request line commented out with a hash is skipped
  it("sends nothing for a request line commented out with a hash", function()
    local requests = DOCUMENT.get_document({ "# GET https://api.example.com/old" }, "api.http")

    assert.equal(0, #(requests or {}))
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A visual selection sends only the chosen request lines
  it("sends only the request lines that are visually selected", function()
    -- The selection is editor state: visual line mode, with the cursor and the visual start on line 3.
    stub(vim.api, "nvim_get_mode", { mode = "V", blocking = false })
    stub(vim.api, "nvim_input", true)
    stub(vim.fn, "getpos", { 0, 3, 1, 0 })

    for _, filetype in ipairs { "http", "markdown" } do
      local buf = vim.api.nvim_create_buf(false, true)
      vim.bo[buf].filetype = filetype
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
        "GET https://api.example.com/one",
        "",
        "GET https://api.example.com/two",
      })
      vim.api.nvim_set_current_buf(buf)
      DB.set_current_buffer(buf)

      local requests = assert(DOCUMENT.get_document())
      vim.api.nvim_buf_delete(buf, { force = true })

      assert.is_table(requests, filetype)
      assert.equal(1, #requests, filetype)
      assert.equal("https://api.example.com/two", requests[1].url, filetype)
    end
  end)

  -- @scenario specs/behaviours/http-request-line.feature: Comment lines are dropped above the body and kept inside it
  it("drops the comment above the body and keeps the body lines", function()
    local written = {}
    stub(FS, "get_binary_temp_file", "/unit/tmp/body")
    stub(FS, "open_handle", {
      write = function(self, text)
        table.insert(written, text)
        return self
      end,
      close = function()
        return true
      end,
    })

    local request = parse_lines {
      "POST https://api.example.com/notes",
      "# draft note",
      "",
      "first",
      "// keep this",
      "last",
    }

    assert.is_table(request)
    assert.is_same("first\n// keep this\nlast", request.body_computed)
    assert.is_nil(table.concat(written):find("draft note", 1, true))
  end)
end)
