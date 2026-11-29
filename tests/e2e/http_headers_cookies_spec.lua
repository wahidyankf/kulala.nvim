-- End-to-end examples for headers, cookies and the cookie jar. Each test sends a request with the real curl to a server
-- that this spec starts, and asserts the headers the server received or the cookie jar file that curl wrote.
local helper = require("e2e.helper")
local support = require("e2e.http_support")

describe("end-to-end: HTTP headers and cookies", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
    support.reset_cookie_jar()
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
    support.reset_cookie_jar()
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Header lines keep their names and an empty value is still sent
  it("sends X-Client-Name with its value and X-Empty with an empty value", function()
    server = helper.start_server { ["GET /headers"] = { status = 200, body = "ok" } }
    scratch = support.run_file({ "GET " .. server.url("/headers"), "X-Client-Name: kulala", "X-Empty:" }).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("kulala", server.requests[1].headers["x-client-name"])
    assert.is_not_nil(server.requests[1].headers["x-empty"])
    assert.are.equal("", server.requests[1].headers["x-empty"])
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Several Cookie lines are merged into one Cookie header
  it("merges two Cookie lines into one Cookie header that holds both cookies", function()
    server = helper.start_server { ["GET /cookies"] = { status = 200, body = "ok" } }
    scratch = support.run_file({
      "GET " .. server.url("/cookies"),
      "Cookie: session=abc",
      "Cookie: theme=dark",
    }).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("session=abc; theme=dark", server.requests[1].headers.cookie)
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Default headers from the env file apply unless the request sets them
  it("sends the env file default headers and lets the request set Accept", function()
    server = helper.start_server { ["GET /defaults"] = { status = 200, body = "ok" } }
    local folder = support.scratch()
    vim.fn.writefile({
      vim.json.encode { dev = { ["$default_headers"] = { ["X-Api-Version"] = "1", Accept = "text/plain" } } },
    }, folder .. "/http-client.env.json")
    local before = #require("kulala.db").global_data.responses
    scratch = support.open_named({
      "GET " .. server.url("/defaults"),
      "Accept: application/json",
    }, "request.http", folder)
    require("kulala").run()
    helper.wait_for_response(before)

    assert.are.equal(1, #server.requests)
    assert.are.equal("1", server.requests[1].headers["x-api-version"])
    assert.are.equal("application/json", server.requests[1].headers.accept)
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: Responses that set cookies are saved unless write_cookies is off
  for _, row in ipairs { { setting = true, holds = true }, { setting = false, holds = false } } do
    it(
      "write_cookies "
        .. tostring(row.setting)
        .. " "
        .. (row.holds and "saves" or "does not save")
        .. " the sid cookie",
      function()
        server = helper.start_server {
          ["GET /login"] = { status = 200, body = "ok", headers = { ["Set-Cookie"] = "sid=1; Path=/" } },
        }
        scratch = support.run_file({ "GET " .. server.url("/login") }, { write_cookies = row.setting }).dir

        local held = false
        for _, line in ipairs(support.cookie_jar_lines()) do
          local fields = vim.split(line, "\t", { plain = true })
          if #fields >= 7 and fields[6] == "sid" and fields[7] == "1" then held = true end
        end
        assert.are.equal(row.holds, held)
      end
    )
  end

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: A no-cookie-jar tag keeps that request cookies out of the jar
  it("keeps the tmp cookie of a no-cookie-jar request out of the jar", function()
    server = helper.start_server {
      ["GET /plain"] = { status = 200, body = "ok", headers = { ["Set-Cookie"] = "kept=1; Path=/" } },
      ["GET /tagged"] = { status = 200, body = "ok", headers = { ["Set-Cookie"] = "tmp=1; Path=/" } },
    }
    -- A plain request first, so the jar is known to be written; then the tagged request must add nothing.
    support.run_file { "GET " .. server.url("/plain") }
    scratch = support.run_file({ "# @no-cookie-jar", "GET " .. server.url("/tagged") }).dir

    local jar = table.concat(support.cookie_jar_lines(), "\n")
    assert.is_not_nil(jar:find("kept", 1, true))
    assert.is_nil(jar:find("tmp", 1, true))
  end)

  -- @scenario specs/behaviours/http-headers-and-cookies.feature: An attach-cookie-jar tag sends the saved jar with the request
  it("sends the saved sid cookie with a request tagged attach-cookie-jar", function()
    server = helper.start_server {
      ["GET /login"] = { status = 200, body = "ok", headers = { ["Set-Cookie"] = "sid=1; Path=/" } },
      ["GET /me"] = { status = 200, body = "ok" },
    }
    support.run_file { "GET " .. server.url("/login") }
    scratch = support.run_file({ "# @attach-cookie-jar", "GET " .. server.url("/me") }).dir

    assert.are.equal(2, #server.requests)
    assert.are.equal("sid=1", server.requests[2].headers.cookie)
  end)
end)
