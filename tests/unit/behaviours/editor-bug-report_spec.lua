-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DOUBLES = require("unit.behaviours.doubles")
local HEALTH = require("kulala.health")
local KULALA = require("kulala")
local SHELL = require("kulala.cmd.shell_utils")

-- Hermetic: the GitHub CLI is a process, so its wrapper (Shell.run) is doubled: it records the command or returns the reply
-- that the CLI would print. The health check reads the machine, so it reports one fixed line. The report window, its
-- keymaps and the messages the user sees are real in-memory editor state. Requests run through the doubled curl.

local REPORT_NAME = "kulala://bug_report"
local PROMPT = "This looks like a bug. Would you like to generate a bug report?"
local ISSUE_URL = "https://github.com/mistweaverco/kulala.nvim/issues/7"

local function contains(text, needle)
  return text:find(needle, 1, true) ~= nil
end

local function messages_include(text)
  return vim.iter(DOUBLES.messages):any(function(message)
    return contains(tostring(message), text)
  end)
end

local function report_buf()
  local buf = vim.fn.bufnr(REPORT_NAME)
  return buf > 0 and buf or nil
end

local function report_text()
  local buf = report_buf()
  return buf and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") or ""
end

-- The leader key is the default backslash in the unit run; the report binds <leader>S, so the test presses the same keys.
local function leader_s()
  return (vim.g.mapleader or "\\") .. "S"
end

describe("Bug report and GitHub issue", function()
  local snapshot, saved_options, base_win

  before_each(function()
    DOUBLES.install()
    snapshot = assert:snapshot()
    saved_options = vim.deepcopy(CONFIG.options)
    base_win = vim.api.nvim_get_current_win()

    stub(HEALTH, "check", function(health)
      health.info("{OS} Linux (unit double)")
    end)
  end)

  after_each(function()
    local buf = report_buf()
    if buf then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= base_win then pcall(vim.api.nvim_win_close, win, true) end
    end
    DOUBLES.reset()
    snapshot:revert()
    CONFIG.options = saved_options
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: The bug report command builds a report and offers a GitHub issue
  it("opens a report window with the report text and offers to post it as a GitHub issue", function()
    DOUBLES.replies["https://api.example.com/login"] = { code = 7 }
    DOUBLES.run { "GET https://api.example.com/login" }

    KULALA.generate_bug_report()

    assert.is_truthy(report_buf())
    assert.is_true(vim.fn.bufwinid(report_buf()) > 0)
    assert.is_true(contains(report_text(), "## Request"))
    assert.is_true(contains(report_text(), "Press `<leader>S` to open a GitHub issue"))
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: Posting without the GitHub CLI warns the user to install it
  it("warns the user to install the GitHub CLI when gh is not on the path", function()
    CONFIG.set { debug = true }
    stub(vim.fn, "executable", 0)

    require("kulala.logger.bug_report").create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_true(messages_include("Please install GitHub CLI to create issues."))
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: Posting while gh is not logged in asks the user to run gh auth login
  it("asks the user to run gh auth login when the GitHub CLI is not logged in", function()
    CONFIG.set { debug = true }
    stub(SHELL, "run", function(_, opts)
      opts.on_error { code = 1, stderr = "To get started with GitHub CLI, please run:  gh auth login\n" }
    end)

    require("kulala.logger.bug_report").create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_true(messages_include("Please run `gh auth login` to authenticate"))
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: A created issue shows a success message with its link
  it("shows the info message Issue created successfully with the link to the issue", function()
    CONFIG.set { debug = true }
    stub(SHELL, "run", function()
      return { code = 0, stdout = '{"html_url":"' .. ISSUE_URL .. '"}', stderr = "" }
    end)

    require("kulala.logger.bug_report").create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_true(messages_include("Issue created successfully: " .. ISSUE_URL))
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: Leader then S in the report window posts the report as a GitHub issue
  it("posts the report as a GitHub issue when the user presses leader then S in the report window", function()
    CONFIG.set { debug = true }
    local sent
    stub(SHELL, "run", function(cmd)
      sent = cmd
      return { code = 0, stdout = '{"html_url":"' .. ISSUE_URL .. '"}', stderr = "" }
    end)
    require("kulala.logger.bug_report").generate_bug_report("Request failed")

    vim.api.nvim_set_current_win(vim.fn.bufwinid(report_buf()))
    vim.api.nvim_feedkeys(leader_s(), "x", false)

    assert.is_truthy(sent)
    assert.is_true(vim.tbl_contains(sent, "api"))
    assert.is_true(vim.tbl_contains(sent, "POST"))
    assert.is_true(vim.tbl_contains(sent, "/repos/mistweaverco/kulala.nvim/issues"))
    assert.is_true(vim.tbl_contains(sent, "title=[BUG] Request failed"))
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: generate_bug_report offers a bug report after each failed request
  it("offers a bug report after a request fails with a connection error when generate_bug_report is on", function()
    CONFIG.set { debug = true, generate_bug_report = true }
    DOUBLES.replies["https://api.example.com/down"] = { code = 7 }
    local prompts = {}
    stub(vim.fn, "confirm", function(prompt)
      table.insert(prompts, prompt)
      return 1
    end)

    DOUBLES.run { "GET https://api.example.com/down" }
    vim.wait(1000, function()
      return report_buf() ~= nil
    end, 5)

    assert.is_true(vim.tbl_contains(prompts, PROMPT))
    assert.is_true(contains(report_text(), "## Title: [BUG]"))
  end)
end)
