-- End-to-end examples for inspect and replay. The inspect view is read from its real buffer, replay sends the last request
-- again to a loopback server over TLS, and the parsed request is read from the plugin's real cache file.
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP inspect and replay", function()
  local server, tls, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    if tls then tls.stop() end
    helper.restore_log()
    server, tls, scratch = nil, nil, nil
  end)

  ---Starts a TLS proxy for the hosts and gives the test a configuration that routes them to it.
  local function use_tls(hosts)
    tls = helper.start_tls(server, hosts)
    helper.fresh_state { additional_curl_options = tls.curl_options }
  end

  ---Returns the text of the inspect view, which the plugin opens as a float named kulala://inspect.
  local function inspect_text()
    local buf = vim.fn.bufnr("kulala://inspect")
    assert(buf > 0, "the inspect view was not opened")
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  end

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Inspect shows the method, URL, headers and body of a request
  it("shows the method, URL, headers and body of the request under the cursor", function()
    scratch = helper.open_http_file {
      "POST https://api.example.com/items",
      "Content-Type: application/json",
      "",
      '{"a": 1}',
    }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    kulala.inspect()

    local text = inspect_text()
    assert.is_not_nil(text:find("POST", 1, true), text)
    assert.is_not_nil(text:find("https://api.example.com/items", 1, true), text)
    assert.is_not_nil(text:find("Content-Type", 1, true), text)
    assert.is_not_nil(text:find('"a": 1', 1, true), text)
  end)

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Inspect in a buffer with no request logs that none were found
  it("logs that no request was found when the buffer holds only a comment", function()
    helper.fresh_state {}
    local notices = helper.record_log()
    scratch = helper.open_http_file { "# no requests here" }
    kulala.inspect()

    ---@param n kulala.test.Notice
    local noted = vim.iter(notices):find(function(n)
      return n.message:find("No requests found in the document", 1, true) ~= nil
    end)
    assert.is_not_nil(noted, "no note says that no requests were found")
  end)

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Replay sends the last request again from any buffer
  it("sends the last request a second time when replay runs from another buffer", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file { "GET https://api.example.com/status" }
    kulala.run()
    helper.wait_for_settle()
    assert.are.equal(1, #server.requests)

    -- a different buffer: another file in the same folder, with no request of its own
    vim.fn.writefile({ "# another file" }, scratch .. "/other.http")
    vim.cmd.edit(vim.fn.fnameescape(scratch .. "/other.http"))
    kulala.replay()
    helper.wait_for_settle()

    assert.are.equal(2, #server.requests)
    assert.are.equal("/status", server.requests[2].target)
  end)

  -- @scenario specs/behaviours/http-inspect-and-replay.feature: Parsing a .http file with two requests saves one request.json file in the cache folder
  it("saves the parsed request as request.json in the cache folder", function()
    server = helper.start_server {
      ["GET /first"] = { status = 200, body = "ok" },
      ["GET /second"] = { status = 200, body = "ok" },
    }
    scratch = helper.open_http_file {
      "GET " .. server.url("/first"),
      "",
      "###",
      "POST " .. server.url("/second"),
    }
    kulala.run()
    helper.wait_for_settle()

    local cache = vim.fn.stdpath("cache") .. "/kulala"
    local saved = vim.fn.glob(cache .. "/request.json", false, true)
    assert.are.equal(1, #saved, "the cache folder should hold one request.json")
    local parsed = vim.json.decode(table.concat(vim.fn.readfile(saved[1]), "\n"))
    assert.are.equal("GET", parsed.method)
    assert.is_not_nil(parsed.url:find("/first", 1, true), "the saved url was " .. tostring(parsed.url))
  end)
end)
