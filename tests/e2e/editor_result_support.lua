-- Helpers for the end-to-end specs of the result window and the request-sending options (specs/behaviours/editor-result-*
-- and editor-config-requests). They read what the user sees: the result buffer, its winbar, the floating windows, the
-- virtual text and the icons that the plugin puts on a request line. Nothing here stands in for a process or the network.
local GLOBALS = require("kulala.globals")
local helper = require("e2e.helper")

local M = {}

local ICON_NAMESPACE = "kulala_inlay_hints"

---The buffer of the result window, or -1 when none is open.
---@return integer
function M.result_buf()
  return vim.fn.bufnr(GLOBALS.UI_ID)
end

---The window that shows the result buffer, or -1 when it is not shown.
---@return integer
function M.result_win()
  return vim.fn.bufwinid(M.result_buf())
end

---The winbar of the result window.
---@return string
function M.winbar()
  local win = M.result_win()
  assert(win > 0, "the result window is not shown")
  return vim.api.nvim_get_option_value("winbar", { win = win })
end

---The text of the result buffer, or an empty string when it is not open.
---@return string
function M.result_text()
  if M.result_buf() < 1 then return "" end
  return helper.result_text()
end

---The floating windows that are open.
---@return integer[]
function M.floating_wins()
  return vim
    .iter(vim.api.nvim_list_wins())
    ---@param win integer
    :filter(function(win)
      return vim.api.nvim_win_get_config(win).relative ~= ""
    end)
    :totable()
end

---The text of every floating window.
---@return string
function M.floats_text()
  local lines = {}
  for _, win in ipairs(M.floating_wins()) do
    vim.list_extend(lines, vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false))
  end
  return table.concat(lines, "\n")
end

---Closes every floating window, so the next test starts with none.
function M.close_floats()
  for _, win in ipairs(M.floating_wins()) do
    pcall(vim.api.nvim_win_close, win, true)
  end
end

---The virtual text that a buffer shows, in every namespace.
---@param buf integer
---@return string
function M.virtual_text(buf)
  local texts = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
    for _, chunk in ipairs(mark[4].virt_text or {}) do
      table.insert(texts, chunk[1])
    end
  end
  return table.concat(texts, " ")
end

---The icons that the plugin puts beside the requests of a buffer (show_icons), as text.
---@param buf integer
---@return string
function M.icons_of(buf)
  local icons = {}
  local ns = vim.api.nvim_create_namespace(ICON_NAMESPACE)
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    for _, chunk in ipairs(mark[4].virt_text or {}) do
      table.insert(icons, chunk[1])
    end
  end
  return table.concat(icons, " ")
end

---Presses keys in the result window, as the user does: the keys run before the call returns.
---@param keys string
function M.press_in_result(keys)
  vim.api.nvim_set_current_win(M.result_win())
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

---Presses keys in the current window, as the user does.
---@param keys string
function M.press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

---Returns true when the result window or a floating window shows the text.
---@param text string
---@return boolean
function M.shows(text)
  return (M.result_text() .. "\n" .. M.floats_text()):find(text, 1, true) ~= nil
end

---Waits until the result window or a floating window shows the text.
---@param text string
function M.wait_for_text(text)
  helper.wait_for("the text " .. text, function()
    return M.shows(text)
  end)
end

---Returns the cells of the first report line whose first cell is label, split on spaces, or {} when none is.
---@param text string
---@param label string
---@return string[]
function M.report_row(text, label)
  for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
    local cells = vim.split(vim.trim(line), "%s+")
    if cells[1] == label then return cells end
  end
  return {}
end

return M
