-- End-to-end examples for specs/behaviours/cli-bug-report.feature. The report window, its health section and the
-- GitHub CLI check run in this Neovim. The health section runs the real curl, and the GitHub CLI check looks up gh on the
-- real PATH, so a test that needs gh to be missing puts an empty folder on PATH.
local Logger = require("kulala.logger")
local helper = require("e2e.helper")
local kulala = require("kulala")
local replace = require("test_helper.replace").replace

local REPORT = "kulala://bug_report"
local QUESTION = "This looks like a bug. Would you like to generate a bug report?"

-- Records each question the plugin asks with vim.fn.confirm, and still asks it: the user answers as usual.
local original_confirm = vim.fn.confirm
local asked = {}

local function record_confirm()
  asked = {}
  replace(vim.fn, "confirm", function(message, choices, ...)
    asked[#asked + 1] = { message = message, choices = choices }
    return original_confirm(message, choices, ...)
  end)
end

local function report_buffer()
  ---@param buf integer
  return vim.iter(vim.api.nvim_list_bufs()):find(function(buf)
    return vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_name(buf):find(REPORT, 1, true) ~= nil
  end)
end

local function report_text()
  local buf = assert(report_buffer(), "the bug report window is not open")
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

-- Presses the leader key then S in the bug report window, the way the window offers to file the issue.
local function file_issue_from_report()
  local buf = assert(report_buffer(), "the bug report window is not open")
  vim.api.nvim_set_current_win(vim.fn.bufwinid(buf))
  vim.api.nvim_feedkeys(vim.keycode("<leader>S"), "x", false)
end

local function with_path(value, body)
  local saved = vim.env.PATH
  vim.env.PATH = value
  local ok, err = pcall(body)
  vim.env.PATH = saved
  assert(ok, err)
end

-- Closes the floating windows a test left open, such as the bug report window, so the next test starts in a normal window.
local function close_floating_windows()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then pcall(vim.api.nvim_win_close, win, true) end
  end
end

describe("end-to-end: bug report window and GitHub issue filing", function()
  local scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    vim.fn.confirm = original_confirm
    helper.restore_log()
    helper.finish(nil, scratch)
    close_floating_windows()
    scratch = nil
  end)

  -- @scenario specs/behaviours/cli-bug-report.feature: An error asks to generate a bug report when generate_bug_report is on
  it("asks whether to generate a bug report after an error, with the choices Yes and No", function()
    helper.fresh_state { generate_bug_report = true }
    record_confirm()

    Logger.error("kulala failed with one line")

    helper.wait_for("the bug report question", function()
      return #asked > 0
    end)
    assert.are.equal(QUESTION, asked[1].message)
    assert.are.equal("&Yes\n&No", asked[1].choices)
  end)

  -- @scenario specs/behaviours/cli-bug-report.feature: The bug report window lists the title, request, error, health and config sections
  it("lists the Title, Request, Error, Health and User Config sections in the report window", function()
    kulala.generate_bug_report()
    helper.wait_for("the bug report window", function()
      return report_buffer() ~= nil
    end)

    local text = report_text()
    for _, heading in ipairs { "## Title:", "## Request", "## Error", "## Health", "## User Config" } do
      assert.is_truthy(text:find(heading, 1, true), "missing section " .. heading)
    end
    -- the Health section comes from the real checks on this machine, so it names the real curl it found
    assert.is_truthy(text:find("{cURL} found", 1, true), text)
  end)

  -- @scenario specs/behaviours/cli-bug-report.feature: Without the GitHub CLI installed a warning asks for it
  it("warns to install the GitHub CLI when the report is filed with gh missing from PATH", function()
    local notices = helper.record_log()
    kulala.generate_bug_report()
    helper.wait_for("the bug report window", function()
      return report_buffer() ~= nil
    end)

    local empty = vim.fn.tempname()
    vim.fn.mkdir(empty, "p")
    scratch = empty
    with_path(empty, function()
      assert.are.equal(0, vim.fn.executable("gh"), "gh is still found on the test PATH")
      file_issue_from_report()
    end)

    ---@param notice kulala.test.Notice
    local found = vim.iter(notices):find(function(notice)
      return notice.message == "Please install GitHub CLI to create issues."
    end)
    assert.is_not_nil(found, "the install warning was not shown")
    assert.are.equal(vim.log.levels.WARN, found.level)
  end)

  -- @scenario specs/behaviours/cli-bug-report.feature: Calling the generate_bug_report function opens the report window
  it("opens the bug report window when the generate_bug_report function is called", function()
    assert.is_nil(report_buffer())

    kulala.generate_bug_report()

    helper.wait_for("the bug report window", function()
      return report_buffer() ~= nil
    end)
    assert.is_truthy(report_text():find("## Title:", 1, true))
  end)
end)
