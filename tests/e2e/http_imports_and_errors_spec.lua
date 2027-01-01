-- End-to-end examples for imports, runs and document errors. Imported and run files are real files in the folder of the
-- request, and their requests reach a loopback server over TLS, so the server records what the imported text sent.
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP imports, runs and document errors", function()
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

  ---Writes a file into the folder of the open request file.
  local function write_here(name, lines)
    vim.fn.writefile(lines, scratch .. "/" .. name)
  end

  ---Puts the cursor on the first line that matches, and runs the request or run line there.
  local function run_at(pattern)
    vim.api.nvim_win_set_cursor(0, { vim.fn.search(pattern, "nw"), 0 })
    kulala.run()
    helper.wait_for_settle()
  end

  -- @scenario specs/behaviours/http-imports-and-errors.feature: Import and run lines bring in another file
  for _, row in ipairs {
    { line = "import ./vars.http", outcome = "the POST request sends the body eu" },
    { line = "run ./other.http", outcome = "the GET request in other.http is sent to api.example.com" },
  } do
    it("follows the line '" .. row.line .. "' and " .. row.outcome, function()
      server = helper.start_server {
        ["GET /status"] = { status = 200, body = "ok" },
        ["POST /echo"] = { status = 200, body = "{}" },
      }
      use_tls { "api.example.com" }
      scratch = helper.open_http_file {
        row.line,
        "",
        "POST " .. server.url("/echo"),
        "Content-Type: text/plain",
        "",
        "{{region}}",
      }
      write_here("vars.http", { "@region=eu" })
      write_here("other.http", { "GET https://api.example.com/status" })
      kulala.run_all()
      helper.wait_for_settle()

      if row.line:find("^import") then
        assert.are.equal(
          "eu",
          ---@param r kulala.test.ReceivedRequest
          vim.iter(server.requests):find(function(r)
            return r.method == "POST"
          end).body
        )
      else
        ---@param r kulala.test.ReceivedRequest
        local got = vim.iter(server.requests):find(function(r)
          return r.method == "GET"
        end)
        assert.is_not_nil(got, "the GET in other.http was not sent")
        assert.are.equal("/status", got.target)
        assert.are.equal("api.example.com", got.headers.host)
      end
    end)
  end

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A run line with a hash name runs that named request
  it("sends the login request once when a run line names it with a hash", function()
    server = helper.start_server { ["GET /login"] = { status = 200, body = "{}" } }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file {
      "# @name login",
      "GET https://api.example.com/login",
      "",
      "###",
      "run #login",
    }
    run_at("^run #login")

    assert.are.equal(1, #server.requests)
    assert.are.equal("/login", server.requests[1].target)
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A run line with variables overrides them for that run
  it("sends the run request to /users/grace when the run line sets user to grace", function()
    server = helper.start_server {
      ["GET /users/grace"] = { status = 200, body = "{}" },
      ["GET /users/ada"] = { status = 200, body = "{}" },
    }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file {
      "@user = ada",
      "",
      "# @name getUser",
      "GET https://api.example.com/users/{{user}}",
      "",
      "###",
      "run #getUser (@user=grace)",
    }
    run_at("^run #getUser")

    assert.are.equal(1, #server.requests)
    assert.are.equal("/users/grace", server.requests[1].target)
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: Nested import and run chains are followed
  it("follows nested run and import lines to the variable they set", function()
    server = helper.start_server { ["POST /echo"] = { status = 200, body = "{}" } }
    use_tls { "api.example.com" }
    scratch = helper.open_http_file {
      "run ./b.http",
      "",
      "POST " .. server.url("/echo"),
      "Content-Type: text/plain",
      "",
      "{{token}}",
    }
    write_here("b.http", { "import ./c.http" })
    write_here("c.http", { "@token=abc" })
    kulala.run_all()
    helper.wait_for_settle()

    assert.are.equal(1, #server.requests)
    assert.are.equal("abc", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A missing import or run file or deep nesting logs a warning
  it("warns that the imported file absent.http was not found", function()
    server = helper.start_server { ["GET /ok"] = { status = 200, body = "{}" } }
    helper.fresh_state {}
    local notices = helper.record_log()
    scratch = helper.open_http_file { "import ./absent.http", "", "GET " .. server.url("/ok") }
    kulala.run_all()
    helper.wait_for_settle()

    ---@param n kulala.test.Notice
    local warned = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.WARN and n.message:find("absent.http", 1, true) ~= nil
    end)
    assert.is_not_nil(warned, "no warning names absent.http")
  end)

  -- @scenario specs/behaviours/http-imports-and-errors.feature: A missing import or run file or deep nesting logs a warning
  it("warns about the nesting depth limit for a chain of more than ten files", function()
    server = helper.start_server { ["GET /deep"] = { status = 200, body = "{}" } }
    helper.fresh_state {}
    local notices = helper.record_log()
    scratch = helper.open_http_file { "run ./n1.http" }
    for i = 1, 11 do
      write_here("n" .. i .. ".http", { "run ./n" .. (i + 1) .. ".http" })
    end
    write_here("n12.http", { "GET " .. server.url("/deep") })
    kulala.run_all()
    helper.wait_for_settle()

    ---@param n kulala.test.Notice
    local warned = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.WARN
        and n.message:find("More than 10 nested run/imports detected", 1, true) ~= nil
    end)
    assert.is_not_nil(warned, "no warning reports the nesting depth limit")

    -- the limit cuts the chain off; the parser must not then fail on the cut-off part
    ---@param n kulala.test.Notice
    local failed = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.ERROR and n.message:find("Errors parsing the document", 1, true) ~= nil
    end)
    assert.is_nil(failed, "the parser failed: " .. tostring(failed and failed.message))
  end)
  -- @scenario specs/behaviours/http-imports-and-errors.feature: A document that cannot be parsed logs a parse error with a traceback
  it("logs an Errors parsing the document error with a traceback", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    -- the traceback is part of the message only in debug mode, where Logger shows every line of it
    helper.fresh_state { debug = true }
    local notices = helper.record_log()
    local questions = helper.record_confirm(2) -- the user answers No
    scratch = helper.open_http_file {
      "GET " .. server.url("/status"),
      "",
      "###",
      "run #login (@token=[abc)",
    }
    kulala.run_all()
    -- a parse error asks whether to make a bug report, and the answer comes back without a key
    helper.wait_for("the bug report question", function()
      return #questions > 0
    end)

    ---@param n kulala.test.Notice
    local failed = vim.iter(notices):find(function(n)
      return n.level == vim.log.levels.ERROR and n.message:find("Errors parsing the document", 1, true) ~= nil
    end)
    assert.is_not_nil(failed, "no error titled Errors parsing the document was logged")
    assert.is_not_nil(failed.message:find("stack traceback:", 1, true), "the error has no traceback")
  end)
end)
