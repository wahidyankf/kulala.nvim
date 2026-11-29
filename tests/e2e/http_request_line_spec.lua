-- End-to-end examples for the request line. Each test sends a request through the plugin's public run API, so the real
-- curl sends it to a server that this spec starts, and asserts what that server received. The host names of the
-- scenarios are reached through curl's own --connect-to option, so the request keeps its host name on the wire.
local DB = require("kulala.db")
local helper = require("e2e.helper")
local kulala = require("kulala")
local support = require("e2e.http_support")

describe("end-to-end: HTTP request line", function()
  local cleanup, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(cleanup, scratch)
    cleanup, scratch = nil, nil
  end)

  ---Starts a recording server behind a TLS terminator that answers for the host names, with a certificate the plugin
  ---trusts through its own certificate setting. The protocol, when given, is the ALPN protocol the terminator offers.
  local function https_fixture(routes, hosts, protocol)
    local server = helper.start_server(routes)
    local pki_dir = support.scratch()
    local pki = support.signed_server(pki_dir, hosts)
    local tls = support.start_tls(server.port, pki, nil, protocol)
    local certificates = {}
    for _, host in ipairs(hosts) do
      certificates[host .. ":443"] = { cacert = pki.ca }
    end
    cleanup = {
      stop = function()
        tls.stop()
        server.stop()
        vim.fn.delete(pki_dir, "rf")
      end,
    }
    return server, { certificates = certificates, additional_curl_options = support.connect_to(hosts, tls.port) }, tls
  end

  ---Starts a recording server on loopback and makes the plugin reach it for the given host name with --connect-to.
  local function http_fixture(routes, host, port_name)
    local server = helper.start_server(routes)
    cleanup = server
    local options = { "--connect-to", ("%s:%s:127.0.0.1:%d"):format(host, port_name, server.port) }
    return server, { additional_curl_options = options }
  end

  -- @scenario specs/behaviours/http-request-line.feature: Method and URL on the request line are sent as written
  for _, row in ipairs {
    { line = "PUT https://api.example.com/users/7", method = "PUT" },
    { line = "https://api.example.com/users/7", method = "GET" },
  } do
    it("sends '" .. row.line .. "' as a " .. row.method .. " for /users/7 on api.example.com", function()
      local server, opts = https_fixture({ [row.method .. " /users/7"] = { status = 200, body = '{"ok": true}' } }, {
        "api.example.com",
      })
      scratch = support.run_file({ row.line }, opts).dir

      assert.are.equal(1, #server.requests)
      assert.are.equal(row.method, server.requests[1].method)
      assert.are.equal("/users/7", server.requests[1].target)
      assert.are.equal("api.example.com", server.requests[1].headers.host)
    end)
  end

  -- @scenario specs/behaviours/http-request-line.feature: Origin-form URL takes its host from the Host header
  it("sends a GET for /status to the host named in the Host header", function()
    local server, opts = http_fixture({ ["GET /status"] = { status = 200, body = "ok" } }, "api.example.com", "80")
    scratch = support.run_file({ "GET /status", "Host: api.example.com" }, opts).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("GET", server.requests[1].method)
    assert.are.equal("/status", server.requests[1].target)
    assert.are.equal("api.example.com", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-request-line.feature: Split URL lines are joined into one URL
  it("joins the split URL lines into one request for /users?page=2", function()
    local server, opts = https_fixture({ ["GET /users"] = { status = 200, body = "[]" } }, { "api.example.com" })
    scratch = support.run_file({ "GET https://api.example.com", "/users", "?page=2" }, opts).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("GET", server.requests[1].method)
    assert.are.equal("/users?page=2", server.requests[1].target)
    assert.are.equal("api.example.com", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A URL without a scheme or an IPv6 host is accepted
  it("sends a URL with no scheme to api.example.com over http", function()
    local server, opts = http_fixture({ ["GET /status"] = { status = 200, body = "ok" } }, "api.example.com", "80")
    scratch = support.run_file({ "GET api.example.com/status" }, opts).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("GET", server.requests[1].method)
    assert.are.equal("/status", server.requests[1].target)
    assert.are.equal("api.example.com", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A URL without a scheme or an IPv6 host is accepted
  it("sends a GET for /status to the IPv6 host [::1]:8080", function()
    local server, opts = http_fixture({ ["GET /status"] = { status = 200, body = "ok" } }, "[::1]", "8080")
    scratch = support.run_file({ "GET [::1]:8080/status" }, opts).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("GET", server.requests[1].method)
    assert.are.equal("/status", server.requests[1].target)
    assert.are.equal("[::1]:8080", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-request-line.feature: An asterisk target is sent with the Host header that names the server
  it("sends an OPTIONS with the target * when the Host header names the server", function()
    local server = helper.start_server { ["OPTIONS *"] = { status = 200, body = "ok" } }
    cleanup = server
    scratch = support.run_file({ "OPTIONS * HTTP/1.1", "Host: 127.0.0.1:" .. server.port }).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("OPTIONS", server.requests[1].method)
    assert.are.equal("*", server.requests[1].target)
  end)

  -- @scenario specs/behaviours/http-request-line.feature: Comment lines are dropped above the body and kept inside it
  it("drops the comment above the body and keeps the # and // lines inside the body", function()
    local server = helper.start_server { ["POST /notes"] = { status = 201, body = "" } }
    cleanup = server
    scratch = support.run_file({
      "POST " .. server.url("/notes"),
      "Content-Type: text/plain",
      "# draft note",
      "",
      "first",
      "// keep this",
      "last",
    }).dir

    assert.are.equal(1, #server.requests)
    local body = server.requests[1].body
    assert.is_nil(body:find("draft note", 1, true))
    assert.are.equal("first\n// keep this\nlast", vim.trim(body))
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A request line commented out with a hash is skipped
  it("sends nothing for a request line that starts with a hash", function()
    local server = helper.start_server { ["GET /old"] = { status = 200, body = "ok" } }
    cleanup = server
    support.run_file { "# GET " .. server.url("/old") }

    vim.wait(500, function()
      return #server.requests > 0
    end)
    assert.are.equal(0, #server.requests)
  end)

  -- @scenario specs/behaviours/http-request-line.feature: A visual selection sends only the chosen request lines
  for _, kind in ipairs { { name = "request.http", ft = "http" }, { name = "notes.md", ft = "markdown" } } do
    it("sends only the selected request to /two from a " .. kind.ft .. " file", function()
      local server = helper.start_server {
        ["GET /one"] = { status = 200, body = "one" },
        ["GET /two"] = { status = 200, body = "two" },
      }
      cleanup = server
      local lines
      if kind.ft == "http" then
        lines = { "### one", "GET " .. server.url("/one"), "", "### two", "GET " .. server.url("/two") }
      else
        lines = {
          "# Notes",
          "",
          "```http",
          "GET " .. server.url("/one"),
          "```",
          "",
          "```http",
          "GET " .. server.url("/two"),
          "```",
        }
      end
      scratch = support.open_named(lines, kind.name)
      -- The plugin reads the selection of the visual line mode it is called in, so the keys leave Neovim in that mode.
      local selection = (kind.ft == "http") and "4GV5G" or "8GV8G"
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(selection, true, false, true), "x", false)

      local before = #DB.global_data.responses
      kulala.run()
      helper.wait_for_response(before)

      assert.are.equal(1, #server.requests)
      assert.are.equal("/two", server.requests[1].target)
    end)
  end

  -- @scenario specs/behaviours/http-request-line.feature: The HTTP version on the request line sets the protocol used
  it("sends the request over HTTP/1.1 when the request line says HTTP/1.1", function()
    local server, opts = https_fixture({ ["GET /status"] = { status = 200, body = "ok" } }, { "api.example.com" })
    scratch = support.run_file({ "GET https://api.example.com/status HTTP/1.1" }, opts).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("/status", server.requests[1].target)
    local response = DB.global_data.responses[#DB.global_data.responses]
    assert.is_truthy(response.headers:find("^HTTP/1%.1 200"), response.headers)
  end)

  -- @scenario specs/behaviours/http-request-line.feature: The HTTP version on the request line sets the protocol used
  it("sends the request over HTTP/2 when the request line says HTTP/2", function()
    local server, opts, tls = https_fixture(
      { ["GET /status"] = { status = 200, body = "ok" } },
      { "api.example.com" },
      "h2"
    )
    scratch = support.run_file({ "GET https://api.example.com/status HTTP/2" }, opts).dir

    helper.wait_for("the TLS terminator to report the HTTP version of the request", function()
      return #tls.versions > 0
    end)
    assert.are.same({ "2.0" }, tls.versions)
    assert.are.equal(1, #server.requests)
    assert.are.equal("/status", server.requests[1].target)
    local response = DB.global_data.responses[#DB.global_data.responses]
    assert.is_truthy(response.headers:find("^HTTP/2 200"), response.headers)
  end)
end)
