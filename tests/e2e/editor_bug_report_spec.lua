-- End-to-end examples for specs/behaviours/editor-bug-report.feature. A request really fails: the plugin runs the real curl
-- against a loopback port that nothing listens on. The report window, its health section and the GitHub CLI check run in
-- this Neovim. Posting an issue needs a GitHub login, so these examples stop at the warning and the offer.
local CMD = require("kulala.cmd")
local helper = require("e2e.helper")
local kulala = require("kulala")
local replace = require("test_helper.replace").replace

local REPORT = "kulala://bug_report"
local QUESTION = "This looks like a bug. Would you like to generate a bug report?"

local original_confirm = vim.fn.confirm
local asked = {}

-- Records each question the plugin asks with vim.fn.confirm and still asks it. In this headless Neovim confirm returns
-- its default answer without reading keys, so the question is recorded and the default answer is the one given.
local function record_confirm()
  asked = {}
  replace(vim.fn, "confirm", function(message, choices, ...)
    asked[#asked + 1] = { message = message, choices = choices }
    return original_confirm(message, choices, ...)
  end)
end

-- Returns a loopback port that nothing listens on: a server starts on it, then stops.
local function closed_port()
  local server = helper.start_server {}
  local port = server.port
  server.stop()
  return port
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

-- Presses the leader key then S in the bug report window.
local function post_from_report()
  local buf = assert(report_buffer(), "the bug report window is not open")
  vim.api.nvim_set_current_win(vim.fn.bufwinid(buf))
  vim.api.nvim_feedkeys(vim.keycode("<leader>S"), "x", false)
end

-- Closes the floating windows a test left open, such as the bug report window, so the next test starts in a normal window.
local function close_floating_windows()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then pcall(vim.api.nvim_win_close, win, true) end
  end
end

describe("end-to-end: bug report and GitHub issue", function()
  local scratch, saved_path

  before_each(function()
    helper.fresh_state {}
    saved_path = vim.env.PATH
  end)

  after_each(function()
    vim.env.PATH = saved_path
    vim.fn.confirm = original_confirm
    helper.restore_log()
    -- let the callbacks the run scheduled, such as the result view, finish before the buffers are wiped
    vim.wait(500, function()
      return false
    end)
    helper.finish(nil, scratch)
    close_floating_windows()
    scratch = nil
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: The bug report command builds a report and offers a GitHub issue
  it("builds a report of the failed request and offers to post it as a GitHub issue", function()
    local notices = helper.record_log()
    local port = closed_port()
    scratch = helper.open_http_file { "GET http://127.0.0.1:" .. port .. "/items" }

    kulala.run()
    helper.wait_for_settle()
    assert.is_true(#notices > 0 or #CMD.queue.responses == 0, "the failed request left no trace")

    -- the report reads the request under the cursor, so the user's http buffer is the window to report from
    vim.api.nvim_set_current_win(vim.fn.bufwinid(vim.fn.bufnr(scratch .. "/request.http")))
    kulala.generate_bug_report()
    helper.wait_for("the bug report window", function()
      return report_buffer() ~= nil
    end)

    local text = report_text()
    assert.is_truthy(text:find("GET http://127.0.0.1:" .. port .. "/items", 1, true), text)
    assert.is_truthy(text:find("Press `<leader>S` to open a GitHub issue", 1, true), text)
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: Posting without the GitHub CLI warns the user to install it
  it("warns the user to install the GitHub CLI when gh is not on the path", function()
    local notices = helper.record_log()
    kulala.generate_bug_report()
    helper.wait_for("the bug report window", function()
      return report_buffer() ~= nil
    end)

    local empty = vim.fn.tempname()
    vim.fn.mkdir(empty, "p")
    scratch = empty
    vim.env.PATH = empty
    assert.are.equal(0, vim.fn.executable("gh"), "gh is still found on the test PATH")
    post_from_report()

    ---@param notice kulala.test.Notice
    local found = vim.iter(notices):find(function(notice)
      return notice.message == "Please install GitHub CLI to create issues."
    end)
    assert.is_not_nil(found, "the install warning was not shown")
    assert.are.equal(vim.log.levels.WARN, found.level)
  end)

  -- @scenario specs/behaviours/editor-bug-report.feature: generate_bug_report offers a bug report after each failed request
  it("offers a bug report after a request fails with a connection error", function()
    helper.fresh_state { generate_bug_report = true }
    record_confirm()
    local port = closed_port()
    scratch = helper.open_http_file { "GET http://127.0.0.1:" .. port .. "/items" }

    kulala.run()
    helper.wait_for("the bug report question", function()
      return #asked > 0
    end)
    helper.wait_for_settle()

    assert.are.equal(QUESTION, asked[1].message)
    assert.are.equal("&Yes\n&No", asked[1].choices)
  end)
end)
