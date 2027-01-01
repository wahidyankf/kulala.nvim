-- End-to-end examples for HTTP environments. The environment files are real JSON and .env files in the folders of the
-- request, and the requests reach a loopback server over TLS through helper.start_tls, so the host names the scenarios use
-- are the names the server receives.
local DB = require("kulala.db")
local helper = require("e2e.helper")
local kulala = require("kulala")

describe("end-to-end: HTTP environments", function()
  local server, tls, scratch
  local restore_env = {}

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    if tls then tls.stop() end
    helper.restore_log()
    for name in pairs(restore_env) do
      vim.uv.os_unsetenv(name)
    end
    restore_env = {}
    vim.g.kulala_selected_env = nil
    server, tls, scratch = nil, nil, nil
  end)

  ---Sets an OS environment variable for one test; after_each removes it.
  local function set_os_env(name, value)
    vim.uv.os_setenv(name, value)
    restore_env[name] = true
  end

  ---Starts a TLS proxy for the hosts and gives the test a configuration that routes them to it.
  local function use_tls(hosts, opts)
    tls = helper.start_tls(server, hosts)
    helper.fresh_state(vim.tbl_extend("force", opts or {}, { additional_curl_options = tls.curl_options }))
  end

  ---Writes a JSON file, such as http-client.env.json, into a folder.
  local function write_json(path, value)
    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    vim.fn.writefile({ vim.json.encode(value) }, path)
  end

  ---Runs the file's first request and waits until its response is shown or the run has settled.
  local function run_and_wait()
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for("the run to settle", function()
      return require("kulala.cmd").queue.status ~= "running"
    end)
    return before
  end

  -- @scenario specs/behaviours/http-environments.feature: Selected environment values fill variables and shared values apply to all
  it("fills the host from the selected environment and the header from the shared values", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "dev.example.com" }
    scratch = helper.open_http_file {
      "GET https://{{host}}/status",
      "X-Api-Version: {{apiVersion}}",
    }
    write_json(scratch .. "/http-client.env.json", {
      ["$shared"] = { apiVersion = 2 },
      dev = { host = "dev.example.com" },
    })
    kulala.set_selected_env("dev")
    helper.wait_for_response(run_and_wait())

    assert.are.equal(1, #server.requests)
    assert.are.equal("/status", server.requests[1].target)
    assert.are.equal("dev.example.com", server.requests[1].headers.host)
    assert.are.equal("2", server.requests[1].headers["x-api-version"])
  end)

  -- The -e option of the CLI sets default_env, so each row sets default_env the way the option does.
  -- @scenario specs/behaviours/http-environments.feature: The default env or the -e option picks the environment used
  for _, row in ipairs {
    { setup = "no -e option is given", default_env = "dev", host = "dev.example.com" },
    { setup = "the command is run with -e prod", default_env = "prod", host = "prod.example.com" },
  } do
    it("picks " .. row.host .. " when " .. row.setup, function()
      server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
      use_tls { "dev.example.com", "prod.example.com" }
      helper.fresh_state(
        vim.tbl_extend("force", { default_env = row.default_env }, { additional_curl_options = tls.curl_options })
      )
      scratch = helper.open_http_file { "GET https://{{host}}/status" }
      write_json(scratch .. "/http-client.env.json", {
        dev = { host = "dev.example.com" },
        prod = { host = "prod.example.com" },
      })
      helper.wait_for_response(run_and_wait())

      assert.are.equal(1, #server.requests)
      assert.are.equal("/status", server.requests[1].target)
      assert.are.equal(row.host, server.requests[1].headers.host)
    end)
  end

  -- @scenario specs/behaviours/http-environments.feature: Private env file values override the shared env file
  it("takes the host from the private env file over the shared env file", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "shared.example.com", "private.example.com" }
    scratch = helper.open_http_file { "GET https://{{host}}/status" }
    write_json(scratch .. "/http-client.env.json", { dev = { host = "shared.example.com" } })
    write_json(scratch .. "/http-client.private.env.json", { dev = { host = "private.example.com" } })
    helper.wait_for_response(run_and_wait())

    assert.are.equal("private.example.com", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-environments.feature: Env files merge from parent folders and .env uses only the nearest
  it("merges an http-client env file from a parent folder", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "dev.example.com" }
    scratch = helper.open_http_file { "GET https://{{host}}/status?v={{apiVersion}}" }
    local child = scratch .. "/child"
    vim.fn.mkdir(child, "p")
    vim.fn.rename(scratch .. "/request.http", child .. "/request.http")
    vim.cmd.edit(vim.fn.fnameescape(child .. "/request.http"))
    write_json(scratch .. "/http-client.env.json", { dev = { apiVersion = 2 } })
    write_json(child .. "/http-client.env.json", { dev = { host = "dev.example.com" } })
    helper.wait_for_response(run_and_wait())

    assert.are.equal("/status?v=2", server.requests[1].target)
    assert.are.equal("dev.example.com", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-environments.feature: Env files merge from parent folders and .env uses only the nearest
  it("uses only the nearest .env file, so a value from a parent .env is sent as text", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "dev.example.com" }
    scratch = helper.open_http_file { "GET https://{{host}}/status?v={{apiVersion}}" }
    local child = scratch .. "/child"
    vim.fn.mkdir(child, "p")
    vim.fn.rename(scratch .. "/request.http", child .. "/request.http")
    vim.cmd.edit(vim.fn.fnameescape(child .. "/request.http"))
    vim.fn.writefile({ "apiVersion=2" }, scratch .. "/.env")
    vim.fn.writefile({ "host=dev.example.com" }, child .. "/.env")
    helper.wait_for_response(run_and_wait())

    assert.are.equal(1, #server.requests)
    assert.are.equal("dev.example.com", server.requests[1].headers.host)
    local target = server.requests[1].target
    assert.is_not_nil(target:find("apiVersion", 1, true), "target was " .. target)
    assert.is_nil(target:find("v=2", 1, true), "target was " .. target)
  end)

  -- @scenario specs/behaviours/http-environments.feature: The http-client env value beats .env, which beats OS environment variables
  it("takes the host from the http-client env file before .env and the OS environment", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "client.example.com", "dotenv.example.com", "os.example.com" }
    set_os_env("host", "os.example.com")
    scratch = helper.open_http_file { "GET https://{{host}}/status" }
    write_json(scratch .. "/http-client.env.json", { dev = { host = "client.example.com" } })
    vim.fn.writefile({ "host=dotenv.example.com" }, scratch .. "/.env")
    helper.wait_for_response(run_and_wait())

    assert.are.equal("client.example.com", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-environments.feature: An OS environment variable is usable as a NAME reference
  it("sends the value of an OS environment variable named in the URL", function()
    server = helper.start_server { ["GET /status"] = { status = 200, body = "ok" } }
    use_tls { "os.example.com" }
    set_os_env("KULALA_TEST_HOST", "os.example.com")
    scratch = helper.open_http_file { "GET https://{{KULALA_TEST_HOST}}/status" }
    helper.wait_for_response(run_and_wait())

    assert.are.equal("/status", server.requests[1].target)
    assert.are.equal("os.example.com", server.requests[1].headers.host)
  end)

  -- @scenario specs/behaviours/http-environments.feature: A missing private env file is created when auth data is stored
  it("creates the private env file when auth data is stored", function()
    scratch = helper.open_http_file { "GET http://127.0.0.1/status" }
    local private = scratch .. "/http-client.private.env.json"
    assert.are.equal(0, vim.fn.filereadable(private))

    require("kulala.parser.env").update_http_client_auth("github", { access_token = "tok" })

    assert.are.equal(1, vim.fn.filereadable(private))
  end)

  -- @scenario specs/behaviours/http-environments.feature: environment_scope decides whether variables are shared between buffers
  for _, row in ipairs {
    { scope = "b", visible = false, value = "{{token}}" },
    { scope = "g", visible = true, value = "abc" },
  } do
    it(
      "environment_scope "
        .. row.scope
        .. " makes the variable "
        .. (row.visible and "visible" or "not visible")
        .. " in buffer B",
      function()
        server = helper.start_server {
          ["GET /a"] = { status = 200, body = "ok" },
          ["POST /b"] = { status = 200, body = "ok" },
        }
        helper.fresh_state { environment_scope = row.scope }
        -- buffer A: a prompt sets the variable, as a user would answer it
        scratch = helper.open_http_file { "# @prompt token", "GET " .. server.url("/a") }
        helper.type_at_prompt("abc")
        helper.wait_for_response(run_and_wait())

        -- buffer B: a request in another file of the same folder uses the variable
        vim.fn.writefile(
          { "POST " .. server.url("/b"), "Content-Type: text/plain", "", "{{token}}" },
          scratch .. "/b.http"
        )
        vim.cmd.edit(vim.fn.fnameescape(scratch .. "/b.http"))
        helper.wait_for_response(run_and_wait())

        ---@param r kulala.test.ReceivedRequest
        local posted = vim.iter(server.requests):find(function(r)
          return r.method == "POST"
        end)
        assert.is_not_nil(posted)
        assert.are.equal(row.value, posted.body)
      end
    )
  end
end)
