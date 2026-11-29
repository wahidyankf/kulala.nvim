-- End-to-end examples for scripts and request flow. The scripts are Lua scripts, which run in the plugin's own Lua state
-- and read and write the same request and global variables. The requests reach a loopback server over TLS.
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP scripts and request flow", function()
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

  -- @scenario specs/behaviours/http-scripts-and-flow.feature: A delay tag waits before the request is sent
  it("waits for the delay tag before the request reaches the server", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file {
      "# @delay 500",
      "GET https://api.example.com/status",
    }
    local started = vim.uv.hrtime()
    kulala.run()
    helper.wait_for_settle()

    assert.are.equal(1, #server.requests)
    local waited_ms = (server.requests[1].received_at - started) / 1e6
    assert.is_true(waited_ms >= 500, ("the request arrived after %.0f ms"):format(waited_ms))
  end)

  -- The pre-request script writes a header to headers_raw, which the request sends as the docs describe.
  for _, source in ipairs { "a file", "an inline block" } do
    -- @scenario specs/behaviours/http-scripts-and-flow.feature: A pre-request script runs before the request is sent
    it("sends the header a pre-request script sets, from " .. source, function()
      server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
      use_tls { "api.example.com" }
      local set_header = 'request.headers_raw["X-Stage"] = "pre"'
      if source == "a file" then
        scratch = helper.open_http_file { "< ./pre.lua", "GET https://api.example.com/status" }
        vim.fn.writefile({ set_header }, scratch .. "/pre.lua")
      else
        scratch = helper.open_http_file {
          "< {%",
          "-- lua",
          set_header,
          "%}",
          "GET https://api.example.com/status",
        }
      end
      kulala.run()
      helper.wait_for_settle()

      assert.are.equal(1, #server.requests)
      assert.are.equal("pre", server.requests[1].headers["x-stage"])
    end)
  end

  -- @scenario specs/behaviours/http-scripts-and-flow.feature: A post-request script runs after the response arrives
  it("stores the response status in a global variable that the later request sends", function()
    server = helper.start_server {
      ["GET /status"] = { status = 200, body = "ok" },
      ["POST /after"] = { status = 200, body = "{}" },
    }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file {
      "GET https://api.example.com/status",
      "",
      "> {%",
      "  -- lua",
      "  client.global.lastStatus = response.response_code",
      "%}",
      "",
      "###",
      "POST https://api.example.com/after",
      "Content-Type: text/plain",
      "",
      "{{lastStatus}}",
    }
    kulala.run_all()
    helper.wait_for_settle()

    assert.are.equal(2, #server.requests)
    assert.are.equal("/after", server.requests[2].target)
    assert.are.equal("200", server.requests[2].body)
  end)

  -- @scenario specs/behaviours/http-scripts-and-flow.feature: A request.skip call in a pre-request script stops that request
  it("sends no request when a pre-request script calls request.skip", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file {
      "< {%",
      "  -- lua",
      "  request.skip()",
      "%}",
      "GET https://api.example.com/status",
    }
    kulala.run()
    helper.wait_for_settle()

    assert.are.equal(0, #server.requests)
  end)
end)
