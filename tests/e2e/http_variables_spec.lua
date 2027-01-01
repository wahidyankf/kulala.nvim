-- End-to-end examples for HTTP variables. Each test writes a .http file, runs it through the public run API, and asserts
-- what the real curl sent to a loopback server (over TLS where the scenario names an https URL) and what the plugin shows.
local DB = require("kulala.db")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP variables", function()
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

  ---Runs the file with one request, or with every request in it when all is true, and waits for the responses.
  local function run_and_wait(all)
    local before = #DB.global_data.responses
    if all then
      kulala.run_all()
    else
      kulala.run()
    end
    helper.wait_for("the run to settle", function()
      return require("kulala.cmd").queue.status ~= "running"
    end)
    return before
  end

  -- @scenario specs/behaviours/http-variables.feature: An @name=value line sets a variable usable in later references
  for _, name in ipairs { "base_url", "api-key", "retry2" } do
    it("sets the variable " .. name .. " and sends its value in the body", function()
      server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
      scratch = helper.open_http_file {
        "@" .. name .. "=sample",
        "POST " .. server.url("/echo"),
        "Content-Type: text/plain",
        "",
        "{{" .. name .. "}}",
      }
      local before = run_and_wait(false)
      helper.wait_for_response(before)

      assert.are.equal(1, #server.requests)
      assert.are.equal("sample", server.requests[1].body)
    end)
  end

  -- @scenario specs/behaviours/http-variables.feature: A variable value may refer to another variable and expands fully
  it("expands a variable whose value names another variable", function()
    server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file {
      "@first={{second}}",
      "@second=done",
      "POST " .. server.url("/echo"),
      "Content-Type: text/plain",
      "",
      "{{first}}",
    }
    local before = run_and_wait(false)
    helper.wait_for_response(before)

    assert.are.equal("done", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-variables.feature: A nested environment value is read with dotted names
  it("reads a nested environment value with dotted names", function()
    server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
    scratch = helper.open_http_file {
      "POST " .. server.url("/echo"),
      "Content-Type: text/plain",
      "",
      "{{a.b.c}}",
    }
    vim.fn.writefile({ vim.json.encode { dev = { a = { b = { c = "deep" } } } } }, scratch .. "/http-client.env.json")
    local before = run_and_wait(false)
    helper.wait_for_response(before)

    assert.are.equal("deep", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-variables.feature: An unknown variable is sent unchanged and an info note is logged
  it("sends an unknown variable unchanged and logs an info note", function()
    server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
    helper.fresh_state {}
    local notices = helper.record_log()
    scratch = helper.open_http_file {
      "POST " .. server.url("/echo"),
      "Content-Type: text/plain",
      "",
      "{{missingName}}",
    }
    local before = run_and_wait(false)
    helper.wait_for_response(before)

    assert.are.equal("{{missingName}}", server.requests[1].body)
    ---@param n kulala.test.Notice
    local noted = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.INFO and n.message:find("missingName", 1, true) ~= nil
    end)
    assert.is_not_nil(noted, "no info note names missingName: " .. vim.inspect(notices))
  end)

  -- @scenario specs/behaviours/http-variables.feature: An environment value wins over a file variable of the same name
  it("uses the environment value of a name that the file also sets", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "prod.example.com", "local.example.com" }
    scratch = helper.open_http_file {
      "@host=https://local.example.com",
      "GET {{host}}/status",
    }
    vim.fn.writefile(
      { vim.json.encode { dev = { host = "https://prod.example.com" } } },
      scratch .. "/http-client.env.json"
    )
    local before = run_and_wait(false)
    helper.wait_for_response(before)

    assert.are.equal(1, #server.requests)
    assert.are.equal("/status", server.requests[1].target)
    assert.are.equal("prod.example.com", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-variables.feature: A variables_scope of request keeps variables to their own request
  it("keeps a variable of one request out of the next request when variables_scope is request", function()
    server =
      helper.start_server { ["POST /a"] = { status = 200, body = "{}" }, ["POST /b"] = { status = 200, body = "{}" } }
    helper.fresh_state { variables_scope = "request" }
    scratch = helper.open_http_file {
      "@token=abc",
      "POST " .. server.url("/a"),
      "###",
      "POST " .. server.url("/b"),
      "Content-Type: text/plain",
      "",
      "{{token}}",
    }
    local before = run_and_wait(true)
    helper.wait_for_response(before)

    assert.are.equal(2, #server.requests)
    assert.are.equal("{{token}}", server.requests[2].body)
  end)
end)
