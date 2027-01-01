local Config = require("kulala.config")
local Db = require("kulala.db")
local Fs = require("kulala.utils.fs")
local h = require("test_helper")

-- The text a user reads: the colour codes of a run are removed.
local function plain(text)
  return (text:gsub("\27%[[%d;]*m", ""))
end

local function http(...)
  return table.concat({ ... }, "\n")
end

-- A real folder under the temporary directory: every run of a test writes its files here.
local function temp_dir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

local function write(path, text)
  assert(Fs.write_file(path, text), "could not write " .. path)
  return path
end

-- Runs the CLI file as a command line does. The exit is recorded by the stub of os.exit and ends the run there.
local function run_cli(args)
  local saved_arg = _G.arg
  _G.arg = args
  local cli = loadfile("lua/cli/kulala_cli.lua")
  local ok, err = pcall(cli)
  _G.arg = saved_arg
  if not ok and not (type(err) == "table" and err.cli_exit ~= nil) then error(err, 0) end
end

describe("cli options (integration)", function()
  local curl, system, exit_stub, output, exit_code, dir
  local delays, last_cmd
  local real_input, real_secret, real_print, real_stderr, saved_hl

  before_each(function()
    h.delete_all_bufs()
    Db.global_update().responses = {}
    dir = temp_dir()
    delays, last_cmd = {}, nil
    real_input, real_secret = vim.fn.input, vim.fn.inputsecret
    real_print, real_stderr = print, io.stderr
    saved_hl = vim.api.nvim_get_hl(0, { name = "String", link = false })

    exit_stub = stub(os, "exit", function(code)
      exit_code = code
      error({ cli_exit = code }, 0)
    end)

    curl = h.Curl.stub { ["*"] = { body = "" } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        last_cmd = sys.args.cmd
        curl.request(sys)

        local url = sys.args.cmd[#sys.args.cmd]
        if delays[url] then
          local on_exit = sys.args.on_exit
          vim.defer_fn(function()
            on_exit(sys.completed)
          end, delays[url])
        end
      end,
    })

    output = h.Output.stub()
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    exit_stub:revert()
    vim.fn.input, vim.fn.inputsecret = real_input, real_secret
    rawset(_G, "print", real_print)
    rawset(io, "stderr", real_stderr)
    vim.api.nvim_set_hl(0, "String", saved_hl)
    vim.fn.delete(dir, "rf")
    exit_code = nil
    h.System.async = false
  end)

  -- @scenario specs/behaviours/cli-options.feature: The environment option selects the variables of the named environment
  it("sends the request to the host of the environment named by the environment option", function()
    write(
      dir .. "/http-client.env.json",
      vim.json.encode {
        dev = { host = "dev.example.com" },
        prod = { host = "prod.example.com" },
      }
    )
    local path = write(dir .. "/cli.http", http("### Status", "GET https://{{host}}/status"))

    run_cli { path, "-e", "prod" }

    assert.is_same({ "https://prod.example.com/status" }, curl.requests)
  end)

  -- @scenario specs/behaviours/cli-options.feature: The view option shows the chosen part of each response
  it("shows the response headers and not the body for the headers view", function()
    curl.stub { ["https://api.test/create"] = { headers = "HTTP/1.1 201 Created\nX-Trace: 42\n", body = "BODY-4f9c" } }
    local path = write(dir .. "/cli.http", http("### Create", "POST https://api.test/create"))

    run_cli { path, "-v", "headers" }
    local text = plain(table.concat(output.log))

    assert.has_string(text, "X-Trace: 42")
    assert.is_falsy(text:find("BODY-4f9c", 1, true))
  end)

  -- @scenario specs/behaviours/cli-options.feature: The report view prints one request table and one summary after the last request
  it("prints one request table and one summary after the result of the last request", function()
    local path = write(
      dir .. "/cli.http",
      http(
        "### One",
        "GET https://api.test/one",
        "",
        "### Two",
        "GET https://api.test/two",
        "",
        "### Three",
        "GET https://api.test/three"
      )
    )

    run_cli { path, "-v", "report" }
    local text = plain(table.concat(output.log))

    local _, tables = text:gsub("Line URL", "")
    local _, summaries = text:gsub("Summary", "")
    local third_star, stars = 0, 0
    for at in text:gmatch("()%*") do
      stars = stars + 1
      if stars == 3 then third_star = at end
    end

    assert.is_same(1, tables)
    assert.is_same(1, summaries)
    assert.is_true(text:find("Line URL", 1, true) > third_star)
    assert.is_true(text:find("Summary", 1, true) > third_star)
    for _, url in ipairs { "https://api.test/one", "https://api.test/two", "https://api.test/three" } do
      local _, count = text:gsub(vim.pesc(url), "")
      assert.is_same(1, count)
    end
  end)

  -- @scenario specs/behaviours/cli-options.feature: A name=value option replaces that variable and a pair without a value is ignored
  it("replaces the variable named by a name=value option and ignores a pair without a value", function()
    local path = write(dir .. "/cli.http", http("### Status", "GET https://{{host}}/status"))

    run_cli { path, "-s", "host=localhost:8080", "token" }

    assert.is_same({ "https://localhost:8080/status" }, curl.requests)
    assert.is_same(0, exit_code)
  end)

  -- @scenario specs/behaviours/cli-options.feature: Prompt and secret variables are not asked for and take values from options or environment
  it("sends the request without asking for the prompt or secret variables", function()
    write(dir .. "/http-client.env.json", vim.json.encode { dev = { user = "alice" } })
    local asked = {}
    ---@diagnostic disable-next-line: duplicate-set-field -- test double: replaces this function on purpose
    vim.fn.input = function(prompt)
      table.insert(asked, prompt)
      return ""
    end
    ---@diagnostic disable-next-line: duplicate-set-field -- test double: replaces this function on purpose
    vim.fn.inputsecret = function(prompt)
      table.insert(asked, prompt)
      return ""
    end
    local path = write(
      dir .. "/cli.http",
      http(
        "### Secure",
        "# @prompt user",
        "# @secret token",
        "GET https://api.test/secure",
        "X-User: {{user}}",
        "X-Token: {{token}}"
      )
    )

    run_cli { path, "-s", "token=s3cret" }
    local sent = table.concat(last_cmd or {}, " ")

    assert.is_same({}, asked)
    assert.is_same({ "https://api.test/secure" }, curl.requests)
    assert.is_truthy(sent:find("X-User:%s?alice"))
    assert.is_truthy(sent:find("X-Token:%s?s3cret"))
  end)

  -- @scenario specs/behaviours/cli-options.feature: The halt option stops the run after the first failed request
  it("stops after the failed request when the halt option is given", function()
    curl.stub { ["https://api.test/two"] = { code = 124, body = "" } }
    local path = write(
      dir .. "/cli.http",
      http(
        "### One",
        "GET https://api.test/one",
        "",
        "### Two",
        "GET https://api.test/two",
        "",
        "### Three",
        "GET https://api.test/three"
      )
    )

    run_cli { path, "--halt" }

    assert.is_same({ "https://api.test/one", "https://api.test/two" }, curl.requests)
    assert.is_same(1, exit_code)
    assert.has_string(plain(table.concat(output.log)), "Status: FAIL")
  end)

  -- @scenario specs/behaviours/cli-options.feature: The mono option prints output without colour codes
  it("prints the output without colour codes for the mono option", function()
    local path = write(dir .. "/cli.http", http("### Status", "GET https://api.test/status"))

    run_cli { path, "--mono" }
    local text = table.concat(output.log)

    assert.is_falsy(text:find("\27", 1, true))
    assert.has_string(text, "Status: OK")
  end)

  -- @scenario specs/behaviours/cli-options.feature: Without the mono option headers and results use the colours of the theme
  it("colours the status line with the highlight colour of the theme when the mono option is not given", function()
    vim.api.nvim_set_hl(0, "String", { fg = 0x00ff00 })
    local path = write(dir .. "/cli.http", http("### Status", "GET https://api.test/status"))

    run_cli { path }

    local text = table.concat(output.log)

    assert.has_string(text, "\27[38;2;0;255;0mStatus: OK\27[0m")
    assert.has_string(text, "\27[38;2;0;255;0mR\27[0m")
  end)

  -- @scenario specs/behaviours/cli-options.feature: Each finished response prints a star and the run prints dots while it waits
  it("prints dots while a request waits and one star for each finished response", function()
    delays["https://api.test/first"] = 1000
    delays["https://api.test/second"] = 0
    h.System.async = true
    local path = write(
      dir .. "/cli.http",
      http("### First", "GET https://api.test/first", "", "### Second", "GET https://api.test/second")
    )

    run_cli { path }
    local text = plain(table.concat(output.log))
    local before_first_star = text:match("^(.-)%*")

    assert.is_true(select(2, before_first_star:gsub("%.", "")) > 0)
    assert.is_same(2, select(2, text:gsub("%*", "")))
  end)

  -- @scenario specs/behaviours/cli-options.feature: The help option prints the usage text and exits with status 0
  it("prints the usage text and exits with status 0 for the help option", function()
    rawset(_G, "print", function(...)
      table.insert(output.log, table.concat({ ... }, "\t") .. "\n")
    end)

    run_cli { "--help" }

    assert.has_string(table.concat(output.log), "Usage:")
    assert.is_same(0, exit_code)
  end)

  -- @scenario specs/behaviours/cli-options.feature: A bad option value prints the usage to the error output and exits with status 1
  it("prints the usage to the error output and exits with status 1 for a bad option value", function()
    local err = {}
    rawset(io, "stderr", {
      write = function(_, ...)
        table.insert(err, table.concat { ... })
      end,
    })
    local path = write(dir .. "/cli.http", http("### Status", "GET https://api.test/status"))

    run_cli { path, "-v", "fancy" }
    local text = table.concat(err)

    assert.has_string(text, "Usage:")
    assert.has_string(text, "option '-v'")
    assert.has_string(text, "'headers_body'")
    assert.is_same(1, exit_code)
    assert.is_same({}, curl.requests)
  end)

  -- @scenario specs/behaviours/cli-options.feature: Without options the run uses the default for each setting
  it("uses the dev environment, no halt and the body view when no option is given", function()
    write(dir .. "/http-client.env.json", vim.json.encode { dev = { host = "dev.example.com" } })
    curl.stub { ["https://dev.example.com/status"] = { body = "dev-body" } }
    local path = write(dir .. "/cli.http", http("### Status", "GET https://{{host}}/status"))

    run_cli { path }
    local config = Config.get()

    assert.is_same("dev", config.default_env)
    assert.is_false(config.halt_on_error)
    assert.is_same("body", config.ui.default_view)
    assert.is_same({ "https://dev.example.com/status" }, curl.requests)
    assert.has_string(plain(table.concat(output.log)), "dev-body")
  end)
end)
