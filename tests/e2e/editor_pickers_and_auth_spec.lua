-- End-to-end examples for two warnings in specs/behaviours/editor-pickers-and-auth.feature. The pinned runtime has neither
-- Telescope nor Snacks, so the plugin shows its warning instead of a picker. The keys are pressed as a user presses them.
local helper = require("e2e.helper")

-- Presses keys in the current window, as the user does.
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

-- True when either picker plugin loads. The e2e runtime has neither, so this is false.
local function picker_plugin_installed()
  return pcall(require, "telescope") or pcall(require, "snacks.picker")
end

describe("end-to-end: pickers and the auth manager without a picker plugin", function()
  local folder

  before_each(function()
    helper.fresh_state { global_keymaps = true }
  end)

  after_each(function()
    helper.finish(nil, folder)
    folder = nil
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Request picker warns when the buffer has no readable requests
  it("warns that no requests were found in an empty file and opens no picker", function()
    assert.is_false(picker_plugin_installed())
    folder = helper.open_http_file { "" }
    local windows = #vim.api.nvim_list_wins()
    local notices = helper.record_log()

    press("<leader>Rf")

    helper.restore_log()
    assert.is_truthy(
      ---@param notice kulala.test.Notice
      vim.iter(notices):any(function(notice)
        return notice.message == "No requests found in the document"
      end),
      vim.inspect(notices)
    )
    assert.are.equal(windows, #vim.api.nvim_list_wins())
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager warns when neither Telescope nor Snacks is installed
  it("warns that Telescope or Snacks is required when the auth manager is opened", function()
    assert.is_false(picker_plugin_installed())
    folder = helper.open_http_file { "GET https://example.com/login" }
    local notices = helper.record_log()

    press("<leader>Ru")

    helper.restore_log()
    assert.is_truthy(
      ---@param notice kulala.test.Notice
      vim.iter(notices):any(function(notice)
        return notice.message == "Telescope or Snacks is required for auth token management"
      end),
      vim.inspect(notices)
    )
  end)
end)
