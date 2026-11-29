-- End-to-end examples for specs/behaviours/script-run.feature. Each test sends real requests with the real curl to a
-- loopback server that the test starts. A test asserts what the server received and what the plugin shows.
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local S = require("e2e.script_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: script runs, replay and request failures", function()
  local server, scratch

  before_each(function()
    S.fresh {}
  end)

  after_each(function()
    -- a chunked response held open by a failed test is released, so the run can end before the cleanup waits for it
    if server then server.release() end
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/script-run.feature: Replay sends the last request again from any buffer
  it("replays the last request from another buffer, so the server receives that request again", function()
    server = S.start_server { ["GET /replay"] = { status = 200, body = "{}" } }
    scratch = S.open_scratch({
      ["api/first.http"] = { "GET " .. server.url("/replay") },
      ["api/second.http"] = { "# a different buffer, with no request in it" },
    }, "api/first.http")

    kulala.run()
    S.wait_settled(1)
    vim.cmd.edit(vim.fn.fnameescape(scratch .. "/api/second.http"))
    kulala.replay()
    S.wait_settled(2)

    assert.are.equal(2, #server.requests)
    assert.are.equal("GET", server.requests[2].method)
    assert.are.equal("/replay", server.requests[2].target)
  end)

  for _, row in ipairs {
    { status = 399, result = "successful" },
    { status = 400, result = "failed" },
    { status = 500, result = "failed" },
  } do
    -- @scenario specs/behaviours/script-run.feature: An HTTP status of 400 or more marks the request as failed
    it(("an HTTP status of %d marks the request as %s"):format(row.status, row.result), function()
      server = S.start_server { ["GET /status"] = { status = row.status, body = "{}" } }
      scratch = S.open_scratch({ ["api/request.http"] = { "GET " .. server.url("/status") } }, "api/request.http")

      kulala.run()
      S.wait_settled(1)

      assert.are.equal(row.status, S.last_response().response_code)
      assert.are.equal(row.result == "successful", S.last_response().status)
    end)
  end

  local function three_requests(srv)
    return {
      "GET " .. srv.url("/one"),
      "",
      "###",
      "",
      "GET " .. srv.url("/two"),
      "",
      "###",
      "",
      "GET " .. srv.url("/three"),
    }
  end

  -- @scenario specs/behaviours/script-run.feature: halt_on_error on by default stops the run at the first failed request
  it("with halt_on_error at its default, the third request is not sent after the second fails", function()
    server = S.start_server {
      ["GET /one"] = { status = 200, body = "{}" },
      ["GET /two"] = { status = 500, body = "{}" },
      ["GET /three"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({ ["api/request.http"] = three_requests(server) }, "api/request.http")

    kulala.run_all()
    S.wait_settled(2)
    helper.wait_for("the run to end", function()
      return require("kulala.cmd").queue.status ~= "running"
    end)

    local targets = vim.tbl_map(function(r)
      return r.target
    end, server.requests)
    assert.are.same({ "/one", "/two" }, targets)
  end)

  -- @scenario specs/behaviours/script-run.feature: halt_on_error set to false runs the remaining requests after a failure
  it("with halt_on_error false, the third request is sent after the second fails", function()
    S.fresh { halt_on_error = false }
    server = S.start_server {
      ["GET /one"] = { status = 200, body = "{}" },
      ["GET /two"] = { status = 500, body = "{}" },
      ["GET /three"] = { status = 200, body = "{}" },
    }
    scratch = S.open_scratch({ ["api/request.http"] = three_requests(server) }, "api/request.http")

    kulala.run_all()
    S.wait_settled(3)

    local targets = vim.tbl_map(function(r)
      return r.target
    end, server.requests)
    assert.are.same({ "/one", "/two", "/three" }, targets)
  end)

  -- @scenario specs/behaviours/script-run.feature: A timeout reports that the request timed out and exits with status 124
  -- The one-line notice keeps two lines of the message, so the timeout line shows at debug 4. At the default debug 3
  -- the same text is kept in the response errors, which the Verbose output shows.
  it("a request that outlives request_timeout reports the timeout in milliseconds and exits with status 124", function()
    S.fresh { request_timeout = 500, debug = 4 }
    server = S.start_server { ["GET /slow"] = { status = 200, body = "{}", delay_ms = 2000 } }
    scratch = S.open_scratch({ ["api/request.http"] = { "GET " .. server.url("/slow") } }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_true(S.has_message("Request timed out (500 ms)"), S.messages())
    assert.is_truthy(S.last_response().errors:find("Request timed out (500 ms)", 1, true))
    assert.are.equal(124, S.last_response().code)
  end)

  -- @scenario specs/behaviours/script-run.feature: A failed request logs its URL, its line and the curl error text
  -- The notice names the URL and the line at any debug level. Its curl error line shows at debug 4, because the
  -- one-line notice keeps two lines and the curl trace comes first. The Verbose output holds the full text at debug 3.
  it("a request to a port with nothing listening logs its URL, its line and the curl error", function()
    S.fresh { debug = 4 }
    scratch = S.open_scratch({
      ["api/request.http"] = { "# a leading comment", "", "GET http://127.0.0.1:9/" },
    }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local messages = S.messages()
    assert.is_truthy(messages:find("Errors in request http://127.0.0.1:9/ at line: 3", 1, true), messages)
    assert.is_truthy(messages:find("Failed to connect to 127.0.0.1 port 9", 1, true), messages)
  end)

  -- @scenario specs/behaviours/script-run.feature: A body over ui.max_response_size shows a size notice and the path to the full body
  it("a 5 kilobyte body over a 1 kilobyte limit shows a size notice with the path to the full body", function()
    S.fresh { ui = { max_response_size = 1024 } }
    server = S.start_server {
      ["GET /big"] = { status = 200, headers = { { "Content-Type", "text/plain" } }, body = string.rep("x", 5120) },
    }
    scratch = S.open_scratch({ ["api/request.http"] = { "GET " .. server.url("/big") } }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    local body = S.last_response().body
    assert.is_truthy(body:find("The size of response is > ", 1, true), body)
    local path = body:match("Path to response: (%S+)")
    assert.is_truthy(path, body)
    assert.are.equal(5120, vim.fn.getfsize(path))
    assert.are.equal(path, GLOBALS.BODY_FILE)
  end)

  -- @scenario specs/behaviours/script-run.feature: An empty body shows No response body and points to the Verbose output
  it("a 204 response with no body shows No response body and points to the Verbose output", function()
    server = S.start_server { ["GET /empty"] = { status = 204, body = "" } }
    scratch = S.open_scratch({ ["api/request.http"] = { "GET " .. server.url("/empty") } }, "api/request.http")

    kulala.run()
    S.wait_settled(1)

    assert.is_truthy(helper.result_text():find("No response body (check Verbose output)", 1, true))
  end)

  -- @scenario specs/behaviours/script-run.feature: The accept chunked setting shows each chunk as it arrives
  it("with @accept chunked the first chunk is shown while the server still holds the response open", function()
    server = S.start_server {
      ["GET /stream"] = { status = 200, chunks = { "alpha\n", "beta\n", "gamma\n" }, hold_after = 1 },
    }
    scratch = S.open_scratch({
      ["api/request.http"] = { "# @accept chunked", "GET " .. server.url("/stream") },
    }, "api/request.http")

    kulala.run()
    helper.wait_for("the first chunk to be shown", function()
      return (FS.read_file(GLOBALS.BODY_FILE) or ""):find("alpha", 1, true) ~= nil
    end)
    assert.is_false(server.finished_last_chunk)
    assert.are.equal("running", require("kulala.cmd").queue.status)

    server.release()
    S.wait_settled(1)

    local body = S.last_response().body_raw
    assert.is_truthy(body:find("alpha", 1, true))
    assert.is_truthy(body:find("gamma", 1, true))
  end)
end)
