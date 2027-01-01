-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local Cmd = require("kulala.cmd")
local GLOBALS = require("kulala.globals")
local fs = require("kulala.utils.fs")
local h = require("test_helper")

-- Integration level: the buffer, the env file, the cookie jar and the temp files are real. curl is the stubbed process;
-- it behaves as curl does for these flags: it writes the response cookie to a --cookie-jar file, and it reads a
-- --cookie file to build the Cookie header it sends.
describe("HTTP headers and cookies (integration)", function()
  local curl, system, sent, received_cookie, response_cookie
  local jar = GLOBALS.COOKIES_JAR_FILE

  local function fixture(name)
    return table.concat(vim.fn.readfile(vim.fs.joinpath(vim.uv.cwd(), "tests/functional/fixtures", name)), "\n")
  end

  local function arg_after(cmd, flag)
    for i, item in ipairs(cmd) do
      if item == flag then return cmd[i + 1] end
    end
  end

  local function jar_line(name, value)
    return "localhost\tFALSE\t/\tFALSE\t0\t" .. name .. "\t" .. value .. "\n"
  end

  -- The Cookie header curl builds from a --cookie value: a jar file of name/value lines, or an inline cookie string.
  local function cookie_header(value)
    if not value or not fs.file_exists(value) then return value end

    local cookies = {}
    for _, line in ipairs(vim.split(assert(fs.read_file(value)), "\n", { trimempty = true })) do
      local fields = vim.split(line, "\t")
      if #fields >= 7 then table.insert(cookies, fields[6] .. "=" .. fields[7]) end
    end
    return table.concat(cookies, "; ")
  end

  local function send()
    local finished = false
    Cmd.run_parser(nil, nil, function()
      finished = true
    end)
    vim.wait(3000, function()
      return finished
    end, 10)
    return sent
  end

  before_each(function()
    h.delete_all_bufs()
    fs.delete_file(jar)
    response_cookie = nil
    received_cookie = nil
    curl = h.Curl.stub {
      ["*"] = {
        stats = fixture("stats.json"),
        headers = fixture("request_2_headers.txt"),
      },
    }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        sent = sys.args.cmd
        local jar_path = arg_after(sent, "--cookie-jar")
        if jar_path and response_cookie then
          fs.write_file(jar_path, jar_line(response_cookie[1], response_cookie[2]))
        end
        received_cookie = cookie_header(arg_after(sent, "--cookie"))
        curl.request(sys)
      end,
    })
    sent = nil
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
  end)

  after_each(function()
    h.delete_all_bufs()
    fs.delete_file(jar)
    CONFIG.options.write_cookies = true
    curl.reset()
    system.reset()
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Header lines keep their names and an empty value is still sent
  it("sends header names as written and an empty header with no value", function()
    h.create_buf({
      "GET https://api.example.com/headers",
      "X-Client-Name: kulala",
      "X-Empty:",
    }, "test.http")

    local cmd = send()
    assert.is_true(vim.tbl_contains(cmd, "X-Client-Name:kulala"))
    assert.is_true(vim.tbl_contains(cmd, "X-Empty;"))
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Several Cookie lines are merged into one Cookie header
  it("merges several Cookie lines into one Cookie header", function()
    h.create_buf({
      "GET https://api.example.com/cookies",
      "Cookie: session=abc",
      "Cookie: theme=dark",
    }, "test.http")

    local cmd = send()
    assert.equal("session=abc; theme=dark", received_cookie)
    assert.is_false(vim.tbl_contains(cmd, "Cookie:session=abc"))
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Default headers from the env file apply unless the request sets them
  it("applies the env file default headers unless the request sets them", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    fs.write_file(
      dir .. "/http-client.env.json",
      vim.json.encode {
        [CONFIG.get().default_env] = {
          ["$default_headers"] = { ["X-Api-Version"] = "1", Accept = "text/plain" },
        },
      }
    )

    local lines = { "GET https://api.example.com/headers", "Accept: application/json" }
    fs.write_file(dir .. "/api.http", table.concat(lines, "\n"))
    h.create_buf(lines, dir .. "/api.http")
    require("kulala.db").set_current_buffer()

    local cmd = send()
    vim.fn.delete(dir, "rf")

    assert.is_true(vim.tbl_contains(cmd, "X-Api-Version:1"))
    assert.is_true(vim.tbl_contains(cmd, "Accept:application/json"))
    assert.is_false(vim.tbl_contains(cmd, "Accept:text/plain"))
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Responses that set cookies are saved unless write_cookies is off
  -- @scenario specs/behaviours/editor-config-requests.feature: write_cookies saves response cookies to the cookie jar
  it("saves the response cookie to the jar unless write_cookies is off", function()
    local rows = {
      { true, true },
      { false, false },
    }

    for _, row in ipairs(rows) do
      CONFIG.options.write_cookies = row[1]
      response_cookie = { "sid", "1" }
      h.create_buf({ "GET https://api.example.com/login" }, "test.http")
      send()

      local holds = fs.file_exists(jar) and fs.read_file(jar):find("sid\t1", 1, true) ~= nil
      assert.equal(row[2], holds, tostring(row[1]))
      fs.delete_file(jar)
      h.delete_all_bufs()
    end
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: A no-cookie-jar tag keeps that request cookies out of the jar
  it("keeps the cookies of a no-cookie-jar request out of the jar", function()
    response_cookie = { "tmp", "1" }
    h.create_buf({
      "# @no-cookie-jar",
      "GET https://api.example.com/login",
    }, "test.http")

    send()
    local holds = fs.file_exists(jar) and fs.read_file(jar):find("tmp\t1", 1, true) ~= nil
    assert.is_false(holds)
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: An attach-cookie-jar tag sends the saved jar with the request
  it("sends the saved cookie jar with an attach-cookie-jar request", function()
    fs.write_file(jar, jar_line("sid", "1"))
    h.create_buf({
      "# @attach-cookie-jar",
      "GET https://api.example.com/account",
    }, "test.http")

    send()
    assert.is_true(received_cookie:find("sid=1", 1, true) ~= nil, tostring(received_cookie))
  end)
end)
