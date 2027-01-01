local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Db = require("kulala.db")
local Env = require("kulala.parser.env")
local Internal = require("kulala.internal_processing")
local percent_decode = require("kulala.utils.uri").decode

-- The value of a -H header in a sent command, or nil.
local function header(cmd, name)
  for i, arg in ipairs(cmd) do
    if arg == "-H" and cmd[i + 1]:sub(1, #name + 1) == name .. ":" then return cmd[i + 1]:sub(#name + 2) end
  end
end

local function json(value)
  return vim.json.encode(value)
end

-- Sets a variable in buffer A through the prompt path, then runs a request in buffer B and returns the URL it sent.
local function url_from_other_buffer(scope)
  local buf_a = vim.api.nvim_create_buf(false, true)
  local buf_b = vim.api.nvim_create_buf(false, true)
  table.insert(D.bufs, buf_a)
  table.insert(D.bufs, buf_b)

  Config.get().environment_scope = scope
  vim.api.nvim_set_current_buf(buf_a)
  Db.set_current_buffer(buf_a)

  D.answers["Enter value for variable [myvar]: "] = "abc"
  assert.is_true(Internal.prompt_var("myvar"))

  local res = D.run({ "GET https://example.com/{{myvar}}" }, buf_b)
  return percent_decode(D.url_of(res.sent[1])) -- the URL builder percent-encodes the braces; the server gets the text
end

describe("HTTP environments", function()
  before_each(function()
    D.install()
  end)

  after_each(function()
    D.reset()
  end)

  -- @scenario specs/behaviours/http-environments.feature: Selected environment values fill variables and shared values apply to all
  it("fills the host from the selected environment and the header from the shared values", function()
    D.files["/ws/http/http-client.env.json"] =
      json { ["$shared"] = { apiVersion = "2" }, dev = { host = "dev.example.com" } }
    vim.g.kulala_selected_env = "dev"

    local res = D.run { "GET https://{{host}}/status", "X-Api-Version: {{apiVersion}}" }

    assert.are.same("https://dev.example.com/status", D.url_of(res.sent[1]))
    assert.are.same("2", header(res.sent[1], "X-Api-Version"))
  end)

  -- @scenario specs/behaviours/http-environments.feature: The default env or the -e option picks the environment used
  it("uses the default env when no -e option is given", function()
    D.files["/ws/http/http-client.env.json"] =
      json { dev = { host = "dev.example.com" }, prod = { host = "prod.example.com" } }
    Config.get().default_env = "dev"

    local res = D.run { "GET https://{{host}}/status" }

    assert.are.same("https://dev.example.com/status", D.url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: The default env or the -e option picks the environment used
  it("uses the env named by the -e option", function()
    D.files["/ws/http/http-client.env.json"] =
      json { dev = { host = "dev.example.com" }, prod = { host = "prod.example.com" } }
    Config.get().default_env = "prod" -- what the -e option sets: lua/cli/kulala_cli.lua passes it as default_env

    local res = D.run { "GET https://{{host}}/status" }

    assert.are.same("https://prod.example.com/status", D.url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: Private env file values override the shared env file
  it("uses the private env file value over the shared env file value", function()
    D.files["/ws/http/http-client.env.json"] = json { dev = { host = "shared.example.com" } }
    D.files["/ws/http/http-client.private.env.json"] = json { dev = { host = "private.example.com" } }

    local res = D.run { "GET https://{{host}}/status" }

    assert.are.same("https://private.example.com/status", D.url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: Env files merge from parent folders and .env uses only the nearest
  it("merges http-client env files from the parent folders", function()
    D.cur_dir = "/ws/parent/request"
    D.files["/ws/parent/http-client.env.json"] = json { dev = { apiVersion = "2" } }
    D.files["/ws/parent/request/http-client.env.json"] = json { dev = { host = "dev.example.com" } }

    local res = D.run { "GET https://{{host}}/status?v={{apiVersion}}" }

    assert.are.same("https://dev.example.com/status?v=2", D.url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: Env files merge from parent folders and .env uses only the nearest
  it("reads only the nearest .env file", function()
    D.cur_dir = "/ws/parent/request"
    D.files["/ws/parent/.env"] = "apiVersion=2\n"
    D.files["/ws/parent/request/.env"] = "host=dev.example.com\n"

    local res = D.run { "GET https://{{host}}/status?v={{apiVersion}}" }

    assert.are.same("https://dev.example.com/status?v={{apiVersion}}", percent_decode(D.url_of(res.sent[1])))
  end)

  -- @scenario specs/behaviours/http-environments.feature: The http-client env value beats .env, which beats OS environment variables
  it("prefers the http-client env value over .env and the OS environment", function()
    D.files["/ws/http/http-client.env.json"] = json { dev = { host = "client.example.com" } }
    D.files["/ws/http/.env"] = "host=dotenv.example.com\n"
    D.os_env.host = "os.example.com"

    local res = D.run { "GET https://{{host}}/status" }

    assert.are.same("https://client.example.com/status", D.url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: An OS environment variable is usable as a NAME reference
  it("reads a NAME reference from the OS environment", function()
    D.os_env.KULALA_TEST_HOST = "os.example.com"

    local res = D.run { "GET https://{{KULALA_TEST_HOST}}/status" }

    assert.are.same("https://os.example.com/status", D.url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/http-environments.feature: A missing private env file is created when auth data is stored
  it("creates the private env file when auth data is stored", function()
    assert.is_nil(D.files["/ws/http/http-client.private.env.json"])

    Env.update_http_client_auth("github", { access_token = "tok" })

    local created = D.files["/ws/http/http-client.private.env.json"]
    assert.is_not_nil(created)
    assert.are.same("tok", vim.json.decode(created).dev.Security.Auth.github.auth_data.access_token)
  end)

  -- @scenario specs/behaviours/http-environments.feature: environment_scope decides whether variables are shared between buffers
  it("keeps a variable inside its buffer when environment_scope is b", function()
    local url = url_from_other_buffer("b")

    assert.is_truthy(url:find("{{myvar}}", 1, true))
  end)

  -- @scenario specs/behaviours/http-environments.feature: environment_scope decides whether variables are shared between buffers
  it("shares a variable between buffers when environment_scope is g", function()
    local url = url_from_other_buffer("g")

    assert.are.same("https://example.com/abc", url)
  end)
end)
