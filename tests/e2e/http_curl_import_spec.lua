-- End-to-end examples for pasting a curl command as a request. The + register is served by a real shell command that
-- reads and writes a scratch file, because no clipboard tool (xclip) is installed here; the plugin reads that register
-- with vim.fn.getreg, as it does for a user's paste. Each test checks the lines of the buffer after the paste.
local helper = require("e2e.helper")
local support = require("e2e.http_support")

describe("end-to-end: HTTP curl import", function()
  local scratch

  before_each(function()
    helper.fresh_state {}
    local clipboard = support.scratch() .. "/clipboard.txt"
    vim.g.clipboard = {
      name = "kulala-e2e-file",
      copy = { ["+"] = { "sh", "-c", "cat > " .. clipboard }, ["*"] = { "sh", "-c", "cat > " .. clipboard } },
      paste = {
        ["+"] = { "sh", "-c", "cat " .. clipboard .. " 2>/dev/null" },
        ["*"] = { "sh", "-c", "cat " .. clipboard .. " 2>/dev/null" },
      },
      cache_enabled = 0,
    }
  end)

  after_each(function()
    vim.g.clipboard = nil
    helper.finish(nil, scratch)
    scratch = nil
  end)

  ---Puts text on the + register, pastes it as a request into an empty .http buffer and returns the buffer lines and notices.
  local function paste(text)
    vim.fn.setreg("+", text)
    scratch = support.open_named({ "" }, "request.http")
    local notices = helper.record_log()
    require("kulala").from_curl()
    helper.restore_log()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false), notices
  end

  local function has_line(lines, expected)
    return vim.tbl_contains(lines, expected)
  end

  -- @scenario specs/behaviours/http-curl-import.feature: Text that does not start with curl is not turned into a request
  it("leaves the buffer unchanged for wget and logs that the curl command did not parse", function()
    local lines, notices = paste("wget https://api.example.com/status")

    assert.are.same({ "" }, lines)
    assert.are.equal("Failed to parse curl command", notices[1] and notices[1].message)
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: A curl -X option sets the request method
  it("writes the request line PATCH https://api.example.com/items/1 for curl -X PATCH", function()
    local lines = paste("curl -X PATCH https://api.example.com/items/1")

    assert.is_true(has_line(lines, "PATCH https://api.example.com/items/1"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Curl -H headers become request headers with lower-cased names
  it("writes the header x-trace-id: 42 for curl -H 'X-Trace-Id: 42'", function()
    local lines = paste("curl -H 'X-Trace-Id: 42' https://api.example.com/items")

    assert.is_true(has_line(lines, "x-trace-id: 42"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Curl -d makes the method POST with a form-urlencoded type
  it("writes a POST with the body name=kulala and a form-urlencoded content type for curl -d", function()
    local lines = paste("curl -d 'name=kulala' https://api.example.com/items")

    assert.is_true(has_line(lines, "POST https://api.example.com/items"))
    assert.is_true(has_line(lines, "name=kulala"))
    assert.is_true(has_line(lines, "content-type: application/x-www-form-urlencoded"))
  end)

  -- @scenario specs/behaviours/http-curl-import.feature: Curl --json sets JSON Content-Type and Accept headers
  it("writes the Content-Type and Accept headers as application/json for curl --json", function()
    local lines = paste([[curl --json '{"a": 1}' https://api.example.com/items]])

    assert.is_true(has_line(lines, "content-type: application/json"))
    assert.is_true(has_line(lines, "accept: application/json"))
  end)

  for _, row in ipairs {
    { flag = "--http1.1", protocol = "HTTP/1.1" },
    { flag = "--http2", protocol = "HTTP/2" },
    { flag = "--http3", protocol = "HTTP/3" },
  } do
    -- @scenario specs/behaviours/http-curl-import.feature: Curl http version flags set the HTTP version of the request
    it("writes the request line with " .. row.protocol .. " for curl " .. row.flag, function()
      local lines = paste("curl " .. row.flag .. " https://api.example.com/status")

      assert.is_true(has_line(lines, "GET https://api.example.com/status " .. row.protocol))
    end)
  end

  -- @scenario specs/behaviours/http-curl-import.feature: Pasted -b and -A become Cookie and user-agent headers
  it("writes the user-agent and Cookie headers for curl -A and -b", function()
    local lines = paste("curl -b 'sid=abc' -A 'kulala-test/1.0' https://api.example.com/status")

    assert.is_true(has_line(lines, "user-agent: kulala-test/1.0"))
    assert.is_true(has_line(lines, "Cookie: sid=abc"))
  end)
end)
