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
  local ok, err = pcall((assert(cli)))
  _G.arg = saved_arg
  if not ok and not (type(err) == "table" and err.cli_exit ~= nil) then error(err, 0) end
end

describe("cli run (integration)", function()
  local curl, system, exit_stub
  local output, exit_code, dir

  before_each(function()
    h.delete_all_bufs()
    Db.global_update().responses = {}
    dir = temp_dir()

    exit_stub = stub(os, "exit", function(code)
      exit_code = code
      error({ cli_exit = code }, 0)
    end)

    curl = h.Curl.stub { ["*"] = { body = "" } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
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
    vim.fn.delete(dir, "rf")
    exit_code = nil
  end)

  -- @scenario specs/behaviours/cli-run.feature: Every request in a file is sent and the output ends with a status line
  it("sends every request in a file and ends the output with a status line", function()
    local path = write(
      dir .. "/cli.http",
      http(
        "### Get",
        "GET https://api.test/get",
        "",
        "### Create",
        "POST https://api.test/create",
        "",
        "### Delete",
        "DELETE https://api.test/delete",
        ""
      )
    )

    run_cli { path }
    local text = plain(table.concat(output.log))

    assert.is_same({ "https://api.test/get", "https://api.test/create", "https://api.test/delete" }, curl.requests)
    assert.is_truthy(text:match("Status: OK%s*$"))
  end)

  -- @scenario specs/behaviours/cli-run.feature: A folder run sends top-level .http files and skips .rest files and subfolders
  it("sends the top-level .http files of a folder and skips .rest files and subfolders", function()
    local api = dir .. "/api"
    vim.fn.mkdir(api .. "/nested", "p")
    write(api .. "/a.http", http("### A", "GET https://api.test/a"))
    write(api .. "/b.http", http("### B", "GET https://api.test/b"))
    write(api .. "/c.rest", http("### C", "GET https://api.test/c"))
    write(api .. "/nested/d.http", http("### D", "GET https://api.test/d"))

    run_cli { api }

    assert.is_same({ "https://api.test/a", "https://api.test/b" }, curl.requests)
  end)

  -- @scenario specs/behaviours/cli-run.feature: Several files given in one call run one after another in the order given
  it("runs the files given in one call in the order given", function()
    local first = write(dir .. "/first.http", http("### First", "GET https://api.test/first"))
    local second = write(dir .. "/second.http", http("### Second", "GET https://api.test/second"))

    run_cli { second, first }

    assert.is_same({ "https://api.test/second", "https://api.test/first" }, curl.requests)
  end)

  -- @scenario specs/behaviours/cli-run.feature: The name filter sends only the requests whose name matches exactly
  it("sends only the request whose name matches the name filter exactly", function()
    local path = write(
      dir .. "/cli.http",
      http("### Login", "GET https://api.test/login", "", "### Login Refresh", "GET https://api.test/refresh")
    )

    run_cli { path, "-n", "Login" }

    assert.is_same({ "https://api.test/login" }, curl.requests)
  end)

  -- @scenario specs/behaviours/cli-run.feature: The line filter sends only the request shown at that Line in the list
  it("sends only the request shown at the line given to the line filter", function()
    local path = write(
      dir .. "/cli.http",
      http("### Get", "GET https://api.test/get", "", "", "", "", "### Post", "POST https://api.test/post")
    )

    run_cli { path, "-l", "9" }

    assert.is_same({ "https://api.test/post" }, curl.requests)
  end)

  -- @scenario specs/behaviours/cli-run.feature: The list option prints a Line, Name and URL table per file and sends nothing
  it("prints a Line, Name and URL table for the file and sends nothing", function()
    local path = write(
      dir .. "/cli.http",
      http("### Get", "GET https://api.test/get", "", "### Post", "POST https://api.test/post")
    )

    run_cli { path, "--list" }
    local lines = vim.split(plain(table.concat(output.log)), "\n", { trimempty = true })

    assert.is_same(path, lines[1]:match("^File: (.+)$"))
    assert.is_truthy(lines[2]:match("^Line%s+Name%s+URL%s*$"))
    assert.is_truthy(lines[3]:match("^%s*%d+%s+Get%s+GET https://api.test/get"))
    assert.is_truthy(lines[4]:match("^%s*%d+%s+Post%s+POST https://api.test/post"))
    assert.is_same({}, curl.requests)
  end)

  -- @scenario specs/behaviours/cli-run.feature: Requests without a URL, such as variable-only blocks, are not sent
  it("does not send a block that has no URL", function()
    local path = write(dir .. "/cli.http", http("### Vars", "@token = abc", "", "### Get", "GET https://api.test/get"))

    run_cli { path }

    assert.is_same({ "https://api.test/get" }, curl.requests)
  end)

  -- @scenario specs/behaviours/cli-run.feature: A request that never gets a reply is not counted as a failure
  it("waits ten seconds for a request that never answers and still reports the run as passed", function()
    local path = write(dir .. "/cli.http", http("### Get", "GET https://api.test/get"))
    h.System.async = true

    local started = vim.uv.hrtime()
    run_cli { path }
    local waited_ms = (vim.uv.hrtime() - started) / 1e6
    local text = plain(table.concat(output.log))

    assert.is_true(waited_ms >= 9000)
    assert.is_truthy(text:match("Status: OK%s*$"))
    assert.is_same(0, exit_code)
  end)
end)
