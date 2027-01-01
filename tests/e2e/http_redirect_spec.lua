-- End-to-end examples for the redirect of a response body to a file. Each test sends the request with the real curl
-- through a TLS terminator and checks the file that the plugin left in the folder of the .http file.
local helper = require("e2e.helper")
local support = require("e2e.http_support")

describe("end-to-end: HTTP redirect of responses", function()
  local fixture, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(fixture, scratch)
    fixture, scratch = nil, nil
  end)

  local STATUS_BODY = '{"status": "up"}'

  -- @scenario specs/behaviours/http-redirect-response.feature: A redirect line saves the response body to the file it names
  for _, row in ipairs {
    { redirect = ">> ./out.json", existing = nil, label = "does not exist" },
    { redirect = ">>! ./out.json", existing = "old", label = "holds the text old" },
  } do
    it("with '" .. row.redirect .. "' writes the response body when out.json " .. row.label, function()
      fixture = support.https_fixture({ ["GET /status"] = { status = 200, body = STATUS_BODY } }, { "api.example.com" })
      local folder = support.scratch()
      if row.existing then vim.fn.writefile({ row.existing }, folder .. "/out.json") end
      scratch = support.run_file({ "GET https://api.example.com/status", row.redirect }, fixture.opts, folder).dir

      -- A .json file is formatted by jq in a shell process after the response is shown, so wait until it parses.
      helper.wait_for("out.json to hold the response body", function()
        local saved = support.read(folder .. "/out.json")
        return saved ~= nil and pcall(vim.json.decode, saved)
      end)
      local saved = vim.json.decode((assert(support.read(folder .. "/out.json"))))
      assert.are.equal("up", saved.status)
    end)
  end

  -- @scenario specs/behaviours/http-redirect-response.feature: An existing file without the overwrite redirect is kept and warned about
  it("keeps the old out.json and warns when the overwrite redirect is missing", function()
    fixture = support.https_fixture({ ["GET /status"] = { status = 200, body = STATUS_BODY } }, { "api.example.com" })
    local folder = support.scratch()
    vim.fn.writefile({ "old" }, folder .. "/out.json")
    local result = support.run_file({ "GET https://api.example.com/status", ">> ./out.json" }, fixture.opts, folder)
    scratch = result.dir

    assert.are.equal("old", vim.trim((assert(support.read(folder .. "/out.json")))))
    local warnings = vim.tbl_filter(function(notice)
      return notice.message:find("File already exists", 1, true) ~= nil
    end, result.notices)
    assert.are.equal(1, #warnings)
    assert.are.equal(vim.log.levels.WARN, warnings[1].level)
  end)

  -- @scenario specs/behaviours/http-redirect-response.feature: A function formatter for JSON leaves the redirected response body unformatted
  it("saves the body to out.json unformatted when the JSON formatter is a function", function()
    fixture = support.https_fixture({ ["GET /status"] = { status = 200, body = STATUS_BODY } }, { "api.example.com" })
    fixture.opts.contenttypes = {
      ["application/json"] = {
        formatter = function(body)
          return body:upper()
        end,
      },
    }
    local result = support.run_file({ "GET https://api.example.com/status", ">> ./out.json" }, fixture.opts)
    scratch = result.dir

    assert.is_true(result.settled, "the run did not deliver a response")
    assert.are.equal(STATUS_BODY, support.read(scratch .. "/out.json"))
    -- The file is copied before it is formatted, so only the error report shows that the formatting step failed.
    local errors = vim.tbl_filter(function(notice)
      return notice.level == vim.log.levels.ERROR
    end, result.notices)
    assert.are.same({}, support.messages(errors))
  end)
end)
