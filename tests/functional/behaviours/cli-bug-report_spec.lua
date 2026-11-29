-- Integration binding for cli-bug-report.feature.
-- The real report window, its keymaps, the real health check and the real GitHub CLI process run on this machine. The
-- GitHub CLI is a script in a scratch directory that the tests put first on PATH. It records its arguments and prints the
-- reply of the case under test, so no request leaves the machine.
local CONFIG = require("kulala.config")
local KULALA = require("kulala")
local LOGGER = require("kulala.logger")
local REPORT = require("kulala.logger.bug_report")

vim.g.mapleader = vim.g.mapleader or "\\"

local REPORT_NAME = "kulala://bug_report"
local PROMPT = "This looks like a bug. Would you like to generate a bug report?"
local ISSUE_URL = "https://github.com/mistweaverco/kulala.nvim/issues/7"

local original_path = vim.env.PATH
local scratch -- the scratch directory of the test that runs
local bin_dir
local args_path
local printed -- what the logger wrote with io.write

local function messages_text()
  return vim.api.nvim_exec2("messages", { output = true }).output
end

-- A failure of the process is logged from its exit callback, a fast event, where the logger writes with io.write.
local function shown_text()
  return messages_text() .. table.concat(printed, "\n")
end

local function report_buf()
  local buf = vim.fn.bufnr(REPORT_NAME)
  return buf > 0 and buf or nil
end

local function report_lines()
  local buf = report_buf()
  return buf and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or {}
end

-- Writes a GitHub CLI script that records its arguments and runs the body, then puts the directory first on PATH.
local function fake_gh(body)
  local path = bin_dir .. "/gh"
  vim.fn.writefile({ "#!/bin/sh", "printf '%s\\n' \"$@\" > " .. args_path, body }, path)
  vim.fn.setfperm(path, "rwxr-xr-x")
  vim.env.PATH = bin_dir .. ":" .. original_path
end

-- The arguments that the last GitHub CLI process was called with, one per line.
local function gh_args()
  return vim.fn.filereadable(args_path) == 1 and vim.fn.readfile(args_path) or {}
end

local function has_arg(args, text)
  return vim.tbl_contains(args, text)
end

describe("Bug report window and GitHub issue (integration)", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    printed = {}
    stub(io, "write", function(...)
      table.insert(printed, table.concat { ... })
    end)
    scratch = vim.fn.tempname()
    bin_dir = scratch .. "/bin"
    args_path = scratch .. "/gh-args.txt"
    vim.fn.mkdir(bin_dir, "p")
    CONFIG.set { debug = true }
  end)

  after_each(function()
    local buf = report_buf()
    if buf then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then pcall(vim.api.nvim_win_close, win, true) end
    end
    snapshot:revert()
    vim.env.PATH = original_path
    vim.fn.delete(scratch, "rf")
  end)

  -- @scenario specs/behaviours/cli-bug-report.feature: An error asks to generate a bug report when generate_bug_report is on
  it("an error asks whether to generate a bug report, with the choices Yes and No", function()
    CONFIG.set { debug = true, generate_bug_report = true }
    local asked = {}
    stub(vim.fn, "confirm", function(prompt, choices)
      table.insert(asked, { prompt = prompt, choices = choices })
      return 2
    end)

    LOGGER.error("Something broke")
    vim.wait(2000, function()
      return #asked > 0
    end, 10)

    assert.are.equal(PROMPT, asked[1] and asked[1].prompt)
    assert.are.equal("&Yes\n&No", asked[1] and asked[1].choices)
  end)

  -- @scenario specs/behaviours/cli-bug-report.feature: The bug report window lists the title, request, error, health and config sections
  it("the bug report window lists the Title, Request, Error, Health and User Config sections", function()
    REPORT.generate_bug_report("Request failed")

    local text = table.concat(report_lines(), "\n")
    assert.is_true(text:find("## Title: [BUG] Request failed", 1, true) ~= nil)
    assert.is_true(text:find("## Request", 1, true) ~= nil)
    assert.is_true(text:find("## Error", 1, true) ~= nil)
    assert.is_true(text:find("## Health", 1, true) ~= nil)
    assert.is_true(text:find("## User Config", 1, true) ~= nil)
  end)

  local KEY_ROWS = {
    { key = "q", result = "the window closes" },
    { key = "the leader key then S", result = "a GitHub issue is filed with the report" },
  }

  for _, row in ipairs(KEY_ROWS) do
    -- @scenario specs/behaviours/cli-bug-report.feature: Keys in the bug report window close it or file the report as an issue
    it("pressing " .. row.key .. " in the report window: " .. row.result, function()
      fake_gh([[printf '%s' '{"html_url":"]] .. ISSUE_URL .. [["}']])
      REPORT.generate_bug_report("Request failed")
      local win = vim.fn.bufwinid(report_buf())
      assert.is_true(win > 0, "the report window is open")
      vim.api.nvim_set_current_win(win)

      if row.key == "q" then
        vim.api.nvim_feedkeys("q", "x", false)
        assert.is_false(vim.api.nvim_win_is_valid(win))
      else
        vim.api.nvim_feedkeys((vim.g.mapleader or "\\") .. "S", "x", false)
        local args = gh_args()
        assert.is_true(has_arg(args, "POST"))
        assert.is_true(has_arg(args, "/repos/mistweaverco/kulala.nvim/issues"))
        assert.is_true(has_arg(args, "title=[BUG] Request failed"))
      end
    end)
  end

  -- @scenario specs/behaviours/cli-bug-report.feature: Without the GitHub CLI installed a warning asks for it
  it("filing an issue without the GitHub CLI installed shows the install warning", function()
    vim.env.PATH = scratch -- a directory with no gh in it

    REPORT.create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_true(messages_text():find("Please install GitHub CLI to create issues.", 1, true) ~= nil)
  end)

  local FAILURE_ROWS = {
    {
      failure = "a missing login",
      script = "printf '%s\\n' 'To get started with GitHub CLI, please run:  gh auth login' 1>&2; exit 1",
      message = "GitHub CLI is not authenticated",
      hint = "gh auth login",
    },
    {
      failure = "an error with code 1",
      script = "printf '%s\\n' 'HTTP 422: Validation Failed' 1>&2; exit 1",
      message = "Failed to create issue, code: 1, HTTP 422: Validation Failed",
    },
  }

  for _, row in ipairs(FAILURE_ROWS) do
    -- @scenario specs/behaviours/cli-bug-report.feature: An unauthenticated GitHub CLI prints a login hint and other failures print the code
    it("filing an issue when the GitHub CLI fails with " .. row.failure .. " prints the failure", function()
      fake_gh(row.script)

      REPORT.create_issue("Bug", "Body", { "automated" }, "bug")
      -- the failure is printed from the main loop after the command has exited, so the test waits for it
      vim.wait(3000, function()
        return shown_text():find(row.message, 1, true) ~= nil
      end, 10)

      local text = shown_text()
      assert.is_true(text:find(row.message, 1, true) ~= nil)
      if row.hint then assert.is_true(text:find(row.hint, 1, true) ~= nil) end
    end)
  end

  -- @scenario specs/behaviours/cli-bug-report.feature: A created issue prints its success message and link
  it("a created issue prints the success message with the web link of the issue", function()
    fake_gh([[printf '%s' '{"html_url":"]] .. ISSUE_URL .. [["}']])

    REPORT.create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_true(messages_text():find("Issue created successfully: " .. ISSUE_URL, 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/cli-bug-report.feature: Calling the generate_bug_report function opens the report window
  it("calling the generate_bug_report function of the kulala module opens the report window", function()
    KULALA.generate_bug_report()

    assert.is_truthy(report_buf())
    assert.is_true(vim.fn.bufwinid(report_buf()) > 0)
  end)
end)
