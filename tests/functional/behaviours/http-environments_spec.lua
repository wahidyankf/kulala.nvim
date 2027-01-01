local CONFIG = require("kulala.config")
local Env = require("kulala.parser.env")
local Internal = require("kulala.internal_processing")
local h = require("test_helper")
local kulala = require("kulala")
local replace = require("test_helper.replace").replace
local percent_decode = require("kulala.utils.uri").decode

-- Writes a file with its parent directories, in a real temp directory.
local function write_file(path, content)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(vim.split(content, "\n", { plain = true }), path)
end

-- Writes a document to a real file and opens it, so the buffer has a real path and directory.
local function open_document(path, lines)
  write_file(path, table.concat(lines, "\n"))
  vim.cmd.edit(path)
end

-- The URL that a sent curl command carries, decoded so that braces read as the text the server receives.
local function sent_url(cmd)
  return percent_decode(cmd[#cmd])
end

describe("HTTP environments (behaviours)", function()
  local curl, system, output, dir
  local sent, saved_env, real_input

  local function run_and_wait(n)
    kulala.run()
    system:wait(3000, function()
      return curl.requests_no == n
    end)
  end

  -- Sets a variable through the prompt path in document A, then runs document B and returns the URL it sent.
  local function variable_in_other_buffer(scope)
    CONFIG.setup { debug = true, environment_scope = scope }
    open_document(dir .. "/a.http", { "GET https://example.com/status" })

    replace(vim.fn, "input", function()
      return "abc"
    end)
    local set = Internal.prompt_var("myvar")
    vim.fn.input = real_input
    assert.is_true(set)

    open_document(dir .. "/b.http", { "GET https://example.com/{{myvar}}" })
    curl.stub { ["*"] = { body = "{}" } }
    run_and_wait(1)
    return sent_url(sent[1])
  end

  before_each(function()
    h.delete_all_bufs()
    sent = {}
    dir = vim.fn.tempname()
    saved_env = { host = vim.env.host, KULALA_TEST_HOST = vim.env.KULALA_TEST_HOST }
    real_input = vim.fn.input

    output = h.Output.stub()
    curl = h.Curl.stub {}
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        table.insert(sent, vim.deepcopy(sys.args.cmd))
        curl.request(sys)
      end,
    })

    CONFIG.setup { debug = true }
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.setup {}
    vim.g.kulala_selected_env = nil
    vim.fn.input = real_input
    vim.env.host, vim.env.KULALA_TEST_HOST = saved_env.host, saved_env.KULALA_TEST_HOST
    if dir then vim.fn.delete(dir, "rf") end
  end)

  -- @scenario specs/behaviours/http-environments.feature: Selected environment values fill variables and shared values apply to all
  it("fills the host from the selected environment and the header from the shared values", function()
    write_file(
      dir .. "/http-client.env.json",
      vim.json.encode { ["$shared"] = { apiVersion = "2" }, dev = { host = "dev.example.com" } }
    )
    open_document(dir .. "/req.http", { "GET https://{{host}}/status", "X-Api-Version: {{apiVersion}}" })
    vim.g.kulala_selected_env = "dev"
    curl.stub { ["*"] = { body = "{}" } }

    run_and_wait(1)

    assert.are.same("https://dev.example.com/status", sent_url(sent[1]))
    assert.has_string(table.concat(sent[1], " "), "X-Api-Version:2")
  end)

  -- @scenario specs/behaviours/http-environments.feature: The default env or the -e option picks the environment used
  it("uses the default env when no -e option is given", function()
    write_file(
      dir .. "/http-client.env.json",
      vim.json.encode { dev = { host = "dev.example.com" }, prod = { host = "prod.example.com" } }
    )
    open_document(dir .. "/req.http", { "GET https://{{host}}/status" })
    curl.stub { ["*"] = { body = "{}" } }

    run_and_wait(1)

    assert.are.same("https://dev.example.com/status", sent_url(sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: The default env or the -e option picks the environment used
  it("uses the env named by the -e option", function()
    write_file(
      dir .. "/http-client.env.json",
      vim.json.encode { dev = { host = "dev.example.com" }, prod = { host = "prod.example.com" } }
    )
    open_document(dir .. "/req.http", { "GET https://{{host}}/status" })
    curl.stub { ["*"] = { body = "{}" } }
    CONFIG.setup { debug = true, default_env = "prod" } -- the -e option the CLI passes as default_env

    run_and_wait(1)

    assert.are.same("https://prod.example.com/status", sent_url(sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: Private env file values override the shared env file
  it("uses the private env file value over the shared env file value", function()
    write_file(dir .. "/http-client.env.json", vim.json.encode { dev = { host = "shared.example.com" } })
    write_file(dir .. "/http-client.private.env.json", vim.json.encode { dev = { host = "private.example.com" } })
    open_document(dir .. "/req.http", { "GET https://{{host}}/status" })
    curl.stub { ["*"] = { body = "{}" } }

    run_and_wait(1)

    assert.are.same("https://private.example.com/status", sent_url(sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: Env files merge from parent folders and .env uses only the nearest
  it("merges http-client env files from the parent folders", function()
    write_file(dir .. "/http-client.env.json", vim.json.encode { dev = { apiVersion = "2" } })
    write_file(dir .. "/request/http-client.env.json", vim.json.encode { dev = { host = "dev.example.com" } })
    open_document(dir .. "/request/req.http", { "GET https://{{host}}/status?v={{apiVersion}}" })
    curl.stub { ["*"] = { body = "{}" } }

    run_and_wait(1)

    assert.are.same("https://dev.example.com/status?v=2", sent_url(sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: Env files merge from parent folders and .env uses only the nearest
  it("reads only the nearest .env file", function()
    write_file(dir .. "/.env", "apiVersion=2\n")
    write_file(dir .. "/request/.env", "host=dev.example.com\n")
    open_document(dir .. "/request/req.http", { "GET https://{{host}}/status?v={{apiVersion}}" })
    curl.stub { ["*"] = { body = "{}" } }

    run_and_wait(1)

    assert.are.same("https://dev.example.com/status?v={{apiVersion}}", sent_url(sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: The http-client env value beats .env, which beats OS environment variables
  it("prefers the http-client env value over .env and the OS environment", function()
    vim.env.host = "os.example.com"
    write_file(dir .. "/http-client.env.json", vim.json.encode { dev = { host = "client.example.com" } })
    write_file(dir .. "/.env", "host=dotenv.example.com\n")
    open_document(dir .. "/req.http", { "GET https://{{host}}/status" })
    curl.stub { ["*"] = { body = "{}" } }

    run_and_wait(1)

    assert.are.same("https://client.example.com/status", sent_url(sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: An OS environment variable is usable as a NAME reference
  it("reads a NAME reference from the OS environment", function()
    vim.env.KULALA_TEST_HOST = "os.example.com"
    open_document(dir .. "/req.http", { "GET https://{{KULALA_TEST_HOST}}/status" })
    curl.stub { ["*"] = { body = "{}" } }

    run_and_wait(1)

    assert.are.same("https://os.example.com/status", sent_url(sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: A missing private env file is created when auth data is stored
  it("creates the private env file when auth data is stored", function()
    open_document(dir .. "/req.http", { "GET https://example.com/status" })
    assert.are.same(0, vim.fn.filereadable(dir .. "/http-client.private.env.json"))

    Env.update_http_client_auth("github", { access_token = "tok" })

    assert.are.same(1, vim.fn.filereadable(dir .. "/http-client.private.env.json"))
  end)

  -- @scenario specs/behaviours/http-environments.feature: environment_scope decides whether variables are shared between buffers
  -- @scenario specs/behaviours/editor-config-requests.feature: environment_scope and default_env set request variable scope and the default environment
  it("keeps a variable inside its buffer when environment_scope is b", function()
    local url = variable_in_other_buffer("b")
    assert.is_truthy(url:find("{{myvar}}", 1, true))
  end)

  -- @scenario specs/behaviours/http-environments.feature: environment_scope decides whether variables are shared between buffers
  -- @scenario specs/behaviours/editor-config-requests.feature: environment_scope and default_env set request variable scope and the default environment
  it("shares a variable between buffers when environment_scope is g", function()
    local url = variable_in_other_buffer("g")
    assert.are.same("https://example.com/abc", url)
  end)
end)
