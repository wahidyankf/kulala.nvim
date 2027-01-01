-- End-to-end examples for Shared blocks. The requests that follow a Shared block reach a loopback server over TLS, so the
-- host names are the ones the scenarios name, and the server records what each request carried.
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP shared blocks", function()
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

  ---Runs every request in the file, in order, and waits for the queue to settle.
  local function run_all()
    kulala.run_all()
    helper.wait_for_settle()
  end

  -- @scenario specs/behaviours/http-shared-blocks.feature: Shared variables and metadata apply to the requests that follow
  it("applies a shared variable to the request that follows the Shared block", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file {
      "### Shared",
      "@base=https://api.example.com",
      "",
      "###",
      "GET {{base}}/status",
    }
    run_all()

    assert.are.equal(1, #server.requests)
    assert.are.equal("/status", server.requests[1].target)
    assert.are.equal("api.example.com", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-shared-blocks.feature: A Shared each block runs its shared requests before each request
  it("sends the shared login before each status request", function()
    server = helper.start_server {
      ["POST /login"] = { status = 200, body = "{}" },
      ["GET /status"] = { status = 200, body = "ok" },
    }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file {
      "### Shared each",
      "POST https://api.example.com/login",
      "",
      "###",
      "GET https://api.example.com/status",
      "",
      "###",
      "GET https://api.example.com/status",
    }
    run_all()

    local sent = vim.tbl_map(function(r)
      return r.method .. " " .. r.target
    end, server.requests)
    assert.are.same({ "POST /login", "GET /status", "POST /login", "GET /status" }, sent)
  end)

  -- Shared headers reach the request that follows only when the Shared block uses NOP. Without NOP the block is a request
  -- of its own, and its header stays on that request.
  for _, row in ipairs {
    { form = "uses NOP", block = { "### Shared", "NOP", "X-Shared: yes" }, carries = true },
    {
      form = "does not use NOP",
      block = { "### Shared", "GET https://api.example.com/shared", "X-Shared: yes" },
      carries = false,
    },
  } do
    -- @scenario specs/behaviours/http-shared-blocks.feature: Shared headers apply only when the Shared block uses NOP
    it(
      "sends the shared header " .. (row.carries and "when" or "only when not") .. " the block " .. row.form,
      function()
        server = helper.start_server {
          ["GET /status"] = { status = 200, body = "ok" },
          ["GET /shared"] = { status = 200, body = "ok" },
        }
        use_tls { "api.example.com" }
        local lines = vim.list_extend({}, row.block)
        vim.list_extend(lines, { "", "###", "GET https://api.example.com/status" })
        scratch = helper.open_http_file(lines)
        run_all()

        ---@param r kulala.test.ReceivedRequest
        local status = vim.iter(server.requests):find(function(r)
          return r.target == "/status"
        end)
        assert.is_not_nil(status, "the status request was not sent")
        if row.carries then
          assert.are.equal("yes", status.headers["x-shared"])
        else
          assert.is_nil(status.headers["x-shared"])
        end
      end
    )
  end

  -- @scenario specs/behaviours/http-shared-blocks.feature: A Shared block with no URL runs its scripts only
  it("runs the Shared block script and sends no request for the block", function()
    server = helper.start_server {
      ["GET /status"] = { status = 200, body = "ok" },
      ["POST /after"] = { status = 200, body = "{}" },
    }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file {
      "### Shared",
      "< {%",
      "-- lua",
      "client.global.marker = 1",
      "%}",
      "",
      "###",
      "GET https://api.example.com/status",
      "",
      "###",
      "POST https://api.example.com/after",
      "Content-Type: text/plain",
      "",
      "{{marker}}",
    }
    run_all()

    -- the Shared block sends nothing, so the server sees only the two requests of the file
    assert.are.equal(2, #server.requests)
    assert.are.equal("/status", server.requests[1].target)
    assert.are.equal("1", server.requests[2].body)
  end)
end)
