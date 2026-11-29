-- End-to-end examples for URL encoding. Each test sends the request with the real curl through a TLS terminator, so the
-- URL keeps its https://api.example.com host, and asserts the query the server received.
local helper = require("e2e.helper")
local support = require("e2e.http_support")

describe("end-to-end: HTTP URL encoding", function()
  local fixture, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(fixture, scratch)
    fixture, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/http-url-encoding.feature: Query values are URL encoded unless skipencoded keeps existing escapes
  for _, row in ipairs {
    { option = "always", input = "q=a b", query = "q=a%20b" },
    { option = "skipencoded", input = "q=a b", query = "q=a%20b" },
    { option = "always", input = "q=a%20b", query = "q=a%20b" },
    { option = "skipencoded", input = "q=a%20b", query = "q=a%20b" },
  } do
    it("with urlencode " .. row.option .. " sends '" .. row.input .. "' as the query " .. row.query, function()
      fixture = support.https_fixture({ ["GET /search"] = { status = 200, body = "[]" } }, { "api.example.com" })
      local opts = vim.tbl_extend("force", fixture.opts, { urlencode = row.option })
      scratch = support.run_file({ "GET https://api.example.com/search?" .. row.input }, opts).dir

      assert.are.equal(1, #fixture.server.requests)
      assert.are.equal("/search?" .. row.query, fixture.server.requests[1].target)
    end)
  end

  -- @scenario specs/behaviours/http-url-encoding.feature: urlencode_skip and urlencode_force change which characters are encoded
  for _, row in ipairs {
    { option = "urlencode_skip", pattern = "%+", input = "q=a+b", query = "q=a+b" },
    { option = "urlencode_force", pattern = "%(%)", input = "q=(b)", query = "q=%28b%29" },
  } do
    it(
      "with " .. row.option .. " set to " .. row.pattern .. " sends '" .. row.input .. "' as the query " .. row.query,
      function()
        fixture = support.https_fixture({ ["GET /search"] = { status = 200, body = "[]" } }, { "api.example.com" })
        local opts = vim.tbl_extend("force", fixture.opts, { [row.option] = row.pattern })
        scratch = support.run_file({ "GET https://api.example.com/search?" .. row.input }, opts).dir

        assert.are.equal(1, #fixture.server.requests)
        assert.are.equal("/search?" .. row.query, fixture.server.requests[1].target)
      end
    )
  end
end)
