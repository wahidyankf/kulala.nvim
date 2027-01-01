local D = require("unit.behaviours.doubles")
local X = require("unit.behaviours.cli_doubles")

-- The text a user reads: the colour codes of a run are removed.
local function plain(text)
  return (text:gsub("\27%[[%d;]*m", ""))
end

local function sent_urls()
  return vim.iter(D.sent):map(D.url_of):totable()
end

local function http(...)
  return table.concat({ ... }, "\n")
end

describe("cli-options", function()
  local saved_string

  before_each(function()
    D.install()
    X.install()
    saved_string = vim.api.nvim_get_hl(0, { name = "String", link = false })
  end)

  after_each(function()
    X.reset()
    D.reset()
    vim.api.nvim_set_hl(0, "String", saved_string)
  end)

  -- @scenario specs/behaviours/cli-options.feature: The environment option selects the variables of the named environment
  it("sends the request to the host of the environment named by the environment option", function()
    D.cur_dir = "/unit/p"
    D.files["/unit/p/http-client.env.json"] = vim.json.encode {
      dev = { host = "dev.example.com" },
      prod = { host = "prod.example.com" },
    }
    D.files["/unit/p/cli.http"] = http("### Status", "GET https://{{host}}/status")

    X.run { "/unit/p/cli.http", "-e", "prod" }

    assert.is_same({ "https://prod.example.com/status" }, sent_urls())
  end)

  -- @scenario specs/behaviours/cli-options.feature: The view option shows the chosen part of each response
  it("shows the response headers and not the body for the headers view", function()
    D.files["/unit/p/cli.http"] = http("### Create", "POST https://api.test/create")
    D.replies["https://api.test/create"] = { headers = "HTTP/1.1 201 Created\nX-Trace: 42\n", body = "BODY-4f9c" }

    local run = X.run { "/unit/p/cli.http", "-v", "headers" }
    local text = plain(run.out)

    assert.has_string(text, "X-Trace: 42")
    assert.is_falsy(text:find("BODY-4f9c", 1, true))
  end)

  -- @scenario specs/behaviours/cli-options.feature: The report view prints one request table and one summary after the last request
  it("prints one request table and one summary after the result of the last request", function()
    D.files["/unit/p/cli.http"] = http(
      "### One",
      "GET https://api.test/one",
      "",
      "### Two",
      "GET https://api.test/two",
      "",
      "### Three",
      "GET https://api.test/three"
    )

    local run = X.run { "/unit/p/cli.http", "-v", "report" }
    local text = plain(run.out)

    local _, tables = text:gsub("Line URL", "")
    local _, summaries = text:gsub("Summary", "")
    local third_star = 0
    local stars = 0
    for at in text:gmatch("()%*") do
      stars = stars + 1
      if stars == 3 then third_star = at end
    end

    assert.is_same(1, tables)
    assert.is_same(1, summaries)
    for _, url in ipairs { "https://api.test/one", "https://api.test/two", "https://api.test/three" } do
      local _, count = text:gsub(vim.pesc(url), "")
      assert.is_same(1, count)
    end
    assert.is_true(text:find("Line URL", 1, true) > third_star)
    assert.is_true(text:find("Summary", 1, true) > third_star)
  end)

  -- @scenario specs/behaviours/cli-options.feature: A name=value option replaces that variable and a pair without a value is ignored
  it("replaces the variable named by a name=value option and ignores a pair without a value", function()
    D.files["/unit/p/cli.http"] = http("### Status", "GET https://{{host}}/status")

    local run = X.run { "/unit/p/cli.http", "-s", "host=localhost:8080", "token" }

    assert.is_same({ "https://localhost:8080/status" }, sent_urls())
    assert.is_same({}, D.messages)
    assert.is_true(run.status)
  end)

  -- @scenario specs/behaviours/cli-options.feature: Prompt and secret variables are not asked for and take values from options or environment
  it("sends the request without asking for the prompt or secret variables", function()
    D.cur_dir = "/unit/p"
    D.files["/unit/p/http-client.env.json"] = vim.json.encode { dev = { user = "alice" } }
    D.files["/unit/p/cli.http"] = http(
      "### Secure",
      "# @prompt user",
      "# @secret token",
      "GET https://api.test/secure",
      "X-User: {{user}}",
      "X-Token: {{token}}"
    )

    X.run { "/unit/p/cli.http", "-s", "token=s3cret" }

    ---@param event string
    local asked = vim.iter(D.events):any(function(event)
      return event:match("^ask:") or event:match("^secret:")
    end)
    local sent = table.concat(D.sent[1] or {}, " ")

    assert.is_falsy(asked)
    assert.is_same(1, #D.sent)
    assert.is_truthy(sent:find("X-User:%s?alice"))
    assert.is_truthy(sent:find("X-Token:%s?s3cret"))
  end)

  -- @scenario specs/behaviours/cli-options.feature: The halt option stops the run after the first failed request
  it("stops after the failed request when the halt option is given", function()
    D.files["/unit/p/cli.http"] = http(
      "### One",
      "GET https://api.test/one",
      "",
      "### Two",
      "GET https://api.test/two",
      "",
      "### Three",
      "GET https://api.test/three"
    )
    D.replies["https://api.test/two"] = { code = 124, body = "" }

    local run = X.run { "/unit/p/cli.http", "--halt" }

    assert.is_same({ "https://api.test/one", "https://api.test/two" }, sent_urls())
    assert.is_same(1, run.exit)
    assert.has_string(plain(run.out), "Status: FAIL")
  end)

  -- @scenario specs/behaviours/cli-options.feature: The mono option prints output without colour codes
  it("prints the output without colour codes for the mono option", function()
    D.files["/unit/p/cli.http"] = http("### Status", "GET https://api.test/status")

    local run = X.run { "/unit/p/cli.http", "--mono" }

    assert.is_falsy(run.out:find("\27", 1, true))
    assert.has_string(run.out, "Status: OK")
  end)

  -- @scenario specs/behaviours/cli-options.feature: Without the mono option headers and results use the colours of the theme
  it("colours the status line with the highlight colour of the theme when the mono option is not given", function()
    D.files["/unit/p/cli.http"] = http("### Status", "GET https://api.test/status")
    vim.api.nvim_set_hl(0, "String", { fg = 0x00ff00 })

    local run = X.run { "/unit/p/cli.http" }

    assert.has_string(run.out, "\27[38;2;0;255;0mStatus: OK\27[0m")
    assert.has_string(run.out, "\27[38;2;0;255;0mR\27[0m")
  end)

  -- @scenario specs/behaviours/cli-options.feature: Each finished response prints a star and the run prints dots while it waits
  it("prints dots while a request waits and one star for each finished response", function()
    D.files["/unit/p/cli.http"] =
      http("### First", "GET https://api.test/first", "", "### Second", "GET https://api.test/second")
    D.replies["https://api.test/first"] = { delay = 1000 }
    X.use_clock()

    local run = X.run { "/unit/p/cli.http" }
    local text = plain(run.out)
    local before_first_star = text:match("^(.-)%*")

    assert.is_true(select(2, before_first_star:gsub("%.", "")) > 0)
    assert.is_same(2, select(2, text:gsub("%*", "")))
  end)

  -- @scenario specs/behaviours/cli-options.feature: The help option prints the usage text and exits with status 0
  it("prints the usage text and exits with status 0 for the help option", function()
    local run = X.run { "--help" }

    assert.has_string(run.out, "Usage:")
    assert.is_same(0, run.exit)
  end)

  -- @scenario specs/behaviours/cli-options.feature: A bad option value prints the usage to the error output and exits with status 1
  it("prints the usage to the error output and exits with status 1 for a bad option value", function()
    D.files["/unit/p/cli.http"] = http("### Status", "GET https://api.test/status")

    local run = X.run { "/unit/p/cli.http", "-v", "fancy" }

    assert.has_string(run.err, "Usage:")
    assert.has_string(run.err, "option '-v'")
    assert.has_string(run.err, "'headers_body'")
    assert.is_same(1, run.exit)
    assert.is_same("", run.out)
  end)

  -- @scenario specs/behaviours/cli-options.feature: Without options the run uses the default for each setting
  it("uses the dev environment, no halt and the body view when no option is given", function()
    D.cur_dir = "/unit/p"
    D.files["/unit/p/http-client.env.json"] = vim.json.encode { dev = { host = "dev.example.com" } }
    D.files["/unit/p/cli.http"] = http("### Status", "GET https://{{host}}/status")
    D.replies["https://dev.example.com/status"] = { body = "dev-body" }

    local run = X.run { "/unit/p/cli.http" }
    local config = require("kulala.config").get()

    assert.is_same("dev", config.default_env)
    assert.is_false(config.halt_on_error)
    assert.is_same("body", config.ui.default_view)
    assert.is_same({ "https://dev.example.com/status" }, sent_urls())
    assert.has_string(plain(run.out), "dev-body")
  end)
end)
