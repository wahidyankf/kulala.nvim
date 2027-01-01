-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local HEALTH = require("kulala.health")
local h = require("test_helper")
local kulala = require("kulala")
local revert = require("test_helper.replace").revert

-- Real editor: the report window, its <leader>S keymap, :messages and the request run are real. The GitHub CLI and
-- curl are process stubs, so no network call happens and the tests read the command line that would have run. The health
-- check reads the machine, so it reports one fixed line.

local ISSUE_URL = "https://github.com/mistweaverco/kulala.nvim/issues/7"
local REPORT_NAME = "kulala://bug_report"

local function contains(text, needle)
  return text:find(needle, 1, true) ~= nil
end

local function messages()
  return vim.api.nvim_exec2("messages", { output = true }).output
end

local function report_buf()
  local buf = vim.fn.bufnr(REPORT_NAME)
  return buf > 0 and buf or nil
end

describe("Bug report and GitHub issue (integration)", function()
  local curl, system

  before_each(function()
    h.delete_all_bufs()
    CONFIG.setup { debug = true }
    curl = h.Curl.stub {
      ["*"] = { stats = '{ "response_code": 200 }' },
    }
    stub(HEALTH, "check", function(health)
      health.info("{OS} Linux (integration double)")
    end)
  end)

  after_each(function()
    -- the report window is a float; one left open would take the last window from the next spec's result window
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then pcall(vim.api.nvim_win_close, win, true) end
    end
    h.delete_all_bufs()
    curl.reset()
    if system then system.reset() end
    system = nil
    pcall(function()
      revert(vim.fn, "executable")
    end)
    pcall(function()
      revert(vim.fn, "confirm")
    end)
    pcall(function()
      revert(HEALTH, "check")
    end)
    CONFIG.setup()
  end)

  -- The GitHub CLI is the process that gh runs; its reply is set on the stub before the call.
  local function gh_stub(code, stdout, stderr)
    system = h.System.stub({ "gh" }, {})
    system.args = nil
    system.code = code
    system.stdout = stdout or ""
    system.stderr = stderr or ""
    return system
  end

  -- @scenario specs/behaviours/editor-bug-report.feature: Posting without the GitHub CLI warns the user to install it
  it("tells the user to install the GitHub CLI and runs no gh command when gh is not on the path", function()
    stub(vim.fn, "executable", 0)
    gh_stub(0, '{"html_url":"' .. ISSUE_URL .. '"}')

    require("kulala.logger.bug_report").create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_nil(system.args)
    assert.is_true(contains(messages(), "Please install GitHub CLI to create issues."))
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: Posting while gh is not logged in asks the user to run gh auth login
  it("asks the user to run gh auth login when the GitHub CLI reports it is not logged in", function()
    stub(vim.fn, "executable", 1)
    gh_stub(1, "", "To get started with GitHub CLI, please run:  gh auth login\n")

    require("kulala.logger.bug_report").create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_true(contains(messages(), "Please run `gh auth login` to authenticate"))
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: A created issue shows a success message with its link
  it("shows the info message with the link after gh creates the issue", function()
    stub(vim.fn, "executable", 1)
    gh_stub(0, '{"html_url":"' .. ISSUE_URL .. '"}')

    require("kulala.logger.bug_report").create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_true(contains(messages(), "Issue created successfully: " .. ISSUE_URL))
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: Leader then S in the report window posts the report as a GitHub issue
  it("posts the report as a GitHub issue when the user presses leader then S in the report window", function()
    stub(vim.fn, "executable", 1)
    gh_stub(0, '{"html_url":"' .. ISSUE_URL .. '"}')
    require("kulala.logger.bug_report").generate_bug_report("Request failed")

    vim.api.nvim_set_current_win(vim.fn.bufwinid(report_buf()))
    h.send_keys((vim.g.mapleader or "\\") .. "S")

    assert.is_truthy(system.args)
    assert.is_true(vim.tbl_contains(system.args.cmd, "api"))
    assert.is_true(vim.tbl_contains(system.args.cmd, "POST"))
    assert.is_true(vim.tbl_contains(system.args.cmd, "/repos/mistweaverco/kulala.nvim/issues"))
    assert.is_true(vim.tbl_contains(system.args.cmd, "title=[BUG] Request failed"))
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: generate_bug_report offers a bug report after each failed request
  it("offers a bug report after a request fails with a connection error when generate_bug_report is on", function()
    CONFIG.setup { debug = true, generate_bug_report = true }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
    curl.stub {
      ["http://localhost:3001/down"] = { code = 7 },
    }
    local prompts = {}
    stub(vim.fn, "confirm", function(prompt)
      table.insert(prompts, prompt)
      return 1
    end)
    h.create_buf({ "GET http://localhost:3001/down" }, "test.http")

    kulala.run()
    vim.wait(2000, function()
      return report_buf() ~= nil
    end, 5)

    assert.is_true(vim.tbl_contains(prompts, "This looks like a bug. Would you like to generate a bug report?"))
    assert.is_true(
      contains(table.concat(vim.api.nvim_buf_get_lines(assert(report_buf()), 0, -1, false), "\n"), "## Title: [BUG]")
    )
  end)
end)
