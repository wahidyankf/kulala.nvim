-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT = require("kulala.parser.document")
local ENV = require("kulala.parser.env")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local PARSER = require("kulala.parser.request")

-- Lines are parsed as the plugin parses a buffer. The curl command list is the process boundary: each assertion reads
-- the headers, cookies and cookie-jar options as curl would receive them. The request and environment files are
-- doubles, so nothing reaches the file system.
local function parse_lines(lines)
  local requests = DOCUMENT.get_document(lines, "api.http")
  return (assert(PARSER.parse(requests, requests and requests[1])))
end

local function count_arg(cmd, flag)
  local count = 0
  for _, item in ipairs(cmd) do
    if item == flag then count = count + 1 end
  end
  return count
end

local function arg_after(cmd, flag)
  for i, item in ipairs(cmd) do
    if item == flag then return cmd[i + 1] end
  end
end

describe("HTTP headers and cookies", function()
  local write_cookies
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    stub(ENV, "get_env", {})
    stub(FS, "write_file", true)
    write_cookies = CONFIG.options.write_cookies
    DB.update().http_client_env = {}
    DB.update().http_client_env_shared = {}
  end)

  after_each(function()
    snapshot:revert()
    CONFIG.options.write_cookies = write_cookies
    DB.update().http_client_env = {}
    DB.update().http_client_env_shared = {}
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Header lines keep their names and an empty value is still sent
  it("sends header names as written and an empty header with no value", function()
    local request = parse_lines {
      "GET https://api.example.com/headers",
      "X-Client-Name: kulala",
      "X-Empty:",
    }

    assert.is_table(request)
    assert.is_true(vim.tbl_contains(request.cmd, "X-Client-Name:kulala"))
    assert.is_true(vim.tbl_contains(request.cmd, "X-Empty;"))
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Several Cookie lines are merged into one Cookie header
  it("merges several Cookie lines into one cookie value", function()
    local request = parse_lines {
      "GET https://api.example.com/cookies",
      "Cookie: session=abc",
      "Cookie: theme=dark",
    }

    assert.is_table(request)
    assert.equal(1, count_arg(request.cmd, "--cookie"))
    assert.equal("session=abc; theme=dark", arg_after(request.cmd, "--cookie"))
    assert.is_false(vim.tbl_contains(request.cmd, "Cookie:session=abc"))
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Default headers from the env file apply unless the request sets them
  it("applies the env file default headers unless the request sets them", function()
    DB.update().http_client_env = {
      [CONFIG.get().default_env] = {
        ["$default_headers"] = { ["X-Api-Version"] = "1", Accept = "text/plain" },
      },
    }

    local request = parse_lines {
      "GET https://api.example.com/headers",
      "Accept: application/json",
    }

    assert.is_table(request)
    assert.is_true(vim.tbl_contains(request.cmd, "X-Api-Version:1"))
    assert.is_true(vim.tbl_contains(request.cmd, "Accept:application/json"))
    assert.is_false(vim.tbl_contains(request.cmd, "Accept:text/plain"))
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Responses that set cookies are saved unless write_cookies is off
  it("asks curl to save response cookies to the jar unless write_cookies is off", function()
    local rows = {
      { true, true },
      { false, false },
    }

    for _, row in ipairs(rows) do
      CONFIG.options.write_cookies = row[1]
      local request = parse_lines { "GET https://api.example.com/login" }

      assert.is_table(request)
      assert.equal(row[2], vim.tbl_contains(request.cmd, "--cookie-jar"), tostring(row[1]))
      if row[2] then assert.equal(GLOBALS.COOKIES_JAR_FILE, arg_after(request.cmd, "--cookie-jar")) end
    end
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: A no-cookie-jar tag keeps that request cookies out of the jar
  it("keeps the cookies of a no-cookie-jar request out of the jar", function()
    local request = parse_lines {
      "# @no-cookie-jar",
      "GET https://api.example.com/login",
    }

    assert.is_table(request)
    assert.is_false(vim.tbl_contains(request.cmd, "--cookie-jar"))
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: An attach-cookie-jar tag sends the saved jar with the request
  it("sends the saved cookie jar with an attach-cookie-jar request", function()
    local request = parse_lines {
      "# @attach-cookie-jar",
      "GET https://api.example.com/account",
    }

    assert.is_table(request)
    assert.equal(GLOBALS.COOKIES_JAR_FILE, arg_after(request.cmd, "--cookie"))
  end)
end)
