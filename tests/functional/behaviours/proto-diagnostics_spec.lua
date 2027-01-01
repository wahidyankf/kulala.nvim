-- Integration binding for proto-diagnostics.feature: a real buffer, the real kulala_http parser, and a real file.
local Diagnostics = require("kulala.cmd.diagnostics")
local h = require("test_helper")

describe("Syntax diagnostics (integration)", function()
  local dir

  before_each(function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
  end)

  after_each(function()
    h.delete_all_bufs()
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/proto-diagnostics.feature: A syntax error shows a diagnostic that names the request block
  it("shows the parsing error with the name of the request block that holds it", function()
    local buf =
      h.create_buf({ "# @name login", "GET https://example.com/login", "bad line here" }, dir .. "/login.http")

    Diagnostics.setup(buf)

    local messages = vim.tbl_map(
      ---@param diag vim.Diagnostic
      function(diag)
        return diag.message
      end,
      vim.diagnostic.get(buf)
    )
    assert.same({ "Parsing error [in login]" }, messages)
  end)
end)
