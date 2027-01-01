-- URI helpers for the specs. Neovim 0.13 deprecates vim.uri_from_bufnr, and 0.11 has no vim.uri.from_buf.
local M = {}

---The URI of a buffer: its name when the name already has a scheme, else the file URI of the name, percent-encoded.
---@param buf integer
---@return string
function M.from_buf(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  if name:match("^%a[%w+.-]*:") then return name end
  local escaped = name:gsub("[^%w%-%._~/]", function(char)
    return ("%%%02X"):format(char:byte())
  end)
  return "file://" .. escaped
end

return M
