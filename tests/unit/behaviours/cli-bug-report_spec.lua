-- Unit binding for cli-bug-report.feature.
-- Hermetic: the GitHub CLI is a process, so its wrapper (Shell.run) is a double that returns the reply the CLI would
-- print or calls the failure handler it would call. The health check reads the machine, so it reports one fixed line.
-- The report window, its keymaps, the prompts and the messages the user sees are real in-memory editor state.
local CONFIG = require("kulala.config")
local DOUBLES = require("unit.behaviours.doubles")
local HEALTH = require("kulala.health")
local KULALA = require("kulala")
local LOGGER = require("kulala.logger")
local REPORT = require("kulala.logger.bug_report")
local SHELL = require("kulala.cmd.shell_utils")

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

-- Waits until the prompt that Logger.error schedules has been asked.
local function wait_for_prompt(asked)
  vim.wait(1000, function()
    return #asked > 0
  end, 5)
end

describe("Bug report window and GitHub issue", function()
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
    snapshot:revert()
    DOUBLES.reset()
    CONFIG.options = saved_options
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
    wait_for_prompt(asked)

    assert.are.equal(PROMPT, asked[1] and asked[1].prompt)
    assert.are.equal("&Yes\n&No", asked[1] and asked[1].choices)
  end)

  -- @scenario specs/behaviours/cli-bug-report.feature: The bug report window lists the title, request, error, health and config sections
  it("the bug report window lists the Title, Request, Error, Health and User Config sections", function()
    REPORT.generate_bug_report("Request failed")

    local text = report_text()
    assert.is_true(contains(text, "## Title: [BUG] Request failed"))
    assert.is_true(contains(text, "## Request"))
    assert.is_true(contains(text, "## Error"))
    assert.is_true(contains(text, "## Health"))
    assert.is_true(contains(text, "## User Config"))
  end)

  local KEY_ROWS = {
    {
      key = "q",
      keys = "q",
      result = "the window closes",
      check = function(win, _)
        return not vim.api.nvim_win_is_valid(win)
      end,
    },
    {
      key = "the leader key then S",
      keys = nil,
      result = "a GitHub issue is filed with the report",
      check = function(_, sent)
        return sent ~= nil
          and vim.tbl_contains(sent, "POST")
          and vim.tbl_contains(sent, "/repos/mistweaverco/kulala.nvim/issues")
          and vim.tbl_contains(sent, "title=[BUG] Request failed")
      end,
    },
  }

  for _, row in ipairs(KEY_ROWS) do
    -- @scenario specs/behaviours/cli-bug-report.feature: Keys in the bug report window close it or file the report as an issue
    it("pressing " .. row.key .. " in the report window: " .. row.result, function()
      CONFIG.set { debug = true }
      local sent
      stub(SHELL, "run", function(cmd)
        sent = cmd
        return { code = 0, stdout = '{"html_url":"' .. ISSUE_URL .. '"}', stderr = "" }
      end)
      REPORT.generate_bug_report("Request failed")
      local win = vim.fn.bufwinid(report_buf())
      assert.is_true(win > 0, "the report window is open")

      vim.api.nvim_set_current_win(win)
      vim.api.nvim_feedkeys(row.keys or leader_s(), "x", false)

      assert.is_true(row.check(win, sent), "result: " .. row.result)
    end)
  end

  -- @scenario specs/behaviours/cli-bug-report.feature: Without the GitHub CLI installed a warning asks for it
  it("filing an issue without the GitHub CLI installed shows the install warning", function()
    CONFIG.set { debug = true }
    stub(vim.fn, "executable", 0)

    REPORT.create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_true(messages_include("Please install GitHub CLI to create issues."))
  end)

  local FAILURE_ROWS = {
    {
      failure = "a missing login",
      system = { code = 1, stderr = "To get started with GitHub CLI, please run:  gh auth login\n" },
      message = "GitHub CLI is not authenticated",
      hint = "gh auth login",
    },
    {
      failure = "an error with code 1",
      system = { code = 1, stderr = "HTTP 422: Validation Failed" },
      message = "Failed to create issue, code: 1, HTTP 422: Validation Failed",
    },
  }

  for _, row in ipairs(FAILURE_ROWS) do
    -- @scenario specs/behaviours/cli-bug-report.feature: An unauthenticated GitHub CLI prints a login hint and other failures print the code
    it("filing an issue when the GitHub CLI fails with " .. row.failure .. " prints the failure", function()
      CONFIG.set { debug = true }
      stub(SHELL, "run", function(_, opts)
        opts.on_error(row.system)
      end)

      REPORT.create_issue("Bug", "Body", { "automated" }, "bug")

      assert.is_true(messages_include(row.message))
      if row.hint then assert.is_true(messages_include(row.hint)) end
    end)
  end

  -- @scenario specs/behaviours/cli-bug-report.feature: A created issue prints its success message and link
  it("a created issue prints the success message with the web link of the issue", function()
    CONFIG.set { debug = true }
    stub(SHELL, "run", function()
      return { code = 0, stdout = '{"html_url":"' .. ISSUE_URL .. '"}', stderr = "" }
    end)

    REPORT.create_issue("Bug", "Body", { "automated" }, "bug")

    assert.is_true(messages_include("Issue created successfully: " .. ISSUE_URL))
  end)

  -- @scenario specs/behaviours/cli-bug-report.feature: Calling the generate_bug_report function opens the report window
  it("calling the generate_bug_report function of the kulala module opens the report window", function()
    KULALA.generate_bug_report()

    assert.is_truthy(report_buf())
    assert.is_true(vim.fn.bufwinid(report_buf()) > 0)
  end)
end)
