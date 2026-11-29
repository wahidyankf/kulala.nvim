local D = require("unit.behaviours.doubles")
local X = require("unit.behaviours.cli_doubles")

-- The text a user reads: the colour codes of a run are removed.
local function plain(text)
  return (text:gsub("\27%[[%d;]*m", ""))
end

local function lines_of(text)
  return vim.split(plain(text), "\n", { trimempty = true })
end

local function sent_urls()
  return vim.iter(D.sent):map(D.url_of):totable()
end

local function http(...)
  return table.concat({ ... }, "\n")
end

describe("cli-run", function()
  before_each(function()
    D.install()
    X.install()
  end)

  after_each(function()
    X.reset()
    D.reset()
  end)

  -- @scenario specs/behaviours/cli-run.feature: Every request in a file is sent and the output ends with a status line
  it("sends every request in a file and ends the output with a status line", function()
    D.files["/unit/p/cli.http"] = http(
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

    local run = X.run { "/unit/p/cli.http" }
    local lines = lines_of(run.out)

    assert.is_same({ "https://api.test/get", "https://api.test/create", "https://api.test/delete" }, sent_urls())
    assert.is_same("Status: OK", lines[#lines])
  end)

  -- @scenario specs/behaviours/cli-run.feature: A folder run sends top-level .http files and skips .rest files and subfolders
  it("sends the top-level .http files of a folder and skips .rest files and subfolders", function()
    D.files["/unit/api/a.http"] = http("### A", "GET https://api.test/a")
    D.files["/unit/api/b.http"] = http("### B", "GET https://api.test/b")
    D.files["/unit/api/c.rest"] = http("### C", "GET https://api.test/c")
    D.files["/unit/api/nested/d.http"] = http("### D", "GET https://api.test/d")

    X.run { "/unit/api" }

    assert.is_same({ "https://api.test/a", "https://api.test/b" }, sent_urls())
  end)

  -- @scenario specs/behaviours/cli-run.feature: Several files given in one call run one after another in the order given
  it("runs the files given in one call in the order given", function()
    D.files["/unit/p/first.http"] = http("### First", "GET https://api.test/first")
    D.files["/unit/p/second.http"] = http("### Second", "GET https://api.test/second")

    X.run { "/unit/p/second.http", "/unit/p/first.http" }

    assert.is_same({ "https://api.test/second", "https://api.test/first" }, sent_urls())
  end)

  -- @scenario specs/behaviours/cli-run.feature: The name filter sends only the requests whose name matches exactly
  it("sends only the request whose name matches the name filter exactly", function()
    D.files["/unit/p/cli.http"] =
      http("### Login", "GET https://api.test/login", "", "### Login Refresh", "GET https://api.test/refresh")

    X.run { "/unit/p/cli.http", "-n", "Login" }

    assert.is_same({ "https://api.test/login" }, sent_urls())
  end)

  -- @scenario specs/behaviours/cli-run.feature: The line filter sends only the request shown at that Line in the list
  it("sends only the request shown at the line given to the line filter", function()
    D.files["/unit/p/cli.http"] =
      http("### Get", "GET https://api.test/get", "", "", "", "", "### Post", "POST https://api.test/post")

    X.run { "/unit/p/cli.http", "-l", "9" }

    assert.is_same({ "https://api.test/post" }, sent_urls())
  end)

  -- @scenario specs/behaviours/cli-run.feature: The list option prints a Line, Name and URL table per file and sends nothing
  it("prints a Line, Name and URL table for the file and sends nothing", function()
    D.files["/unit/p/cli.http"] =
      http("### Get", "GET https://api.test/get", "", "### Post", "POST https://api.test/post")

    local run = X.run { "/unit/p/cli.http", "--list" }
    local lines = lines_of(run.out)

    assert.is_same("File: /unit/p/cli.http", lines[1])
    assert.is_truthy(lines[2]:match("^Line%s+Name%s+URL%s*$"))
    assert.is_truthy(lines[3]:match("^%s*%d+%s+Get%s+GET https://api.test/get"))
    assert.is_truthy(lines[4]:match("^%s*%d+%s+Post%s+POST https://api.test/post"))
    assert.is_same({}, sent_urls())
  end)

  -- @scenario specs/behaviours/cli-run.feature: Requests without a URL, such as variable-only blocks, are not sent
  it("does not send a block that has no URL", function()
    D.files["/unit/p/cli.http"] = http("### Vars", "@token = abc", "", "### Get", "GET https://api.test/get")

    X.run { "/unit/p/cli.http" }

    assert.is_same({ "https://api.test/get" }, sent_urls())
  end)

  -- @scenario specs/behaviours/cli-run.feature: A request that never gets a reply is not counted as a failure
  it("waits ten seconds for a request that never answers and still reports the run as passed", function()
    D.files["/unit/p/cli.http"] = http("### Get", "GET https://api.test/get")
    D.replies["https://api.test/get"] = { never = true }
    X.use_clock()

    local run = X.run { "/unit/p/cli.http" }
    local lines = lines_of(run.out)

    assert.is_same(10000, X.waits[1])
    assert.is_true(run.status)
    assert.is_same("Status: OK", lines[#lines])
  end)
end)
