-- Unit coverage for lua/kulala/logger/bug_report.lua: the request that a bug report quotes. The report window is a double of
-- the float, the current request points into a scratch buffer, and the health check sees no executable.
local BugReport = require("kulala.logger.bug_report")
local Db = require("kulala.db")
local Float = require("kulala.ui.float")

describe("kulala.logger.bug_report", function()
  local snapshot, buf

  before_each(function()
    snapshot = assert:snapshot()
    stub(vim.fn, "executable", 0)
    stub(vim.uv, "os_uname", { sysname = "Linux", release = "6.0.0" })
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(
      buf,
      0,
      -1,
      false,
      { "GET https://api.test/first", "", "###", "GET https://api.test/next" }
    )
    Db.current_buffer = buf
    Db.current_request = { start_line = 1, end_line = 2 }
  end)

  after_each(function()
    snapshot:revert()
    Db.current_buffer, Db.current_request = nil, nil
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("quotes the request that starts on the first line of the document", function()
    local shown = {}
    stub(Float, "create", function(report)
      shown = report
      return { buf = buf }
    end)

    BugReport.generate_bug_report("boom")

    local report = table.concat(shown, "\n")
    assert.is_truthy(report:find("```http\nGET https://api.test/first", 1, true), report)
  end)
end)
