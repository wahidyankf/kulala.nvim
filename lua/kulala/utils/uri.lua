-- Percent decoding and URI-to-buffer lookup, as Neovim does them (runtime/lua/vim/uri.lua).
-- Neovim 0.13 moved vim.uri_decode and vim.uri_to_bufnr to vim.uri and deprecated the old names, and 0.11 and 0.12
-- have only the old names. Decoding is the same in all of them, so it lives here. The buffer lookup changed in 0.13,
-- so Neovim's own is used where it is available, and the 0.11 and 0.12 lookup is written out here.

local M = {}

---Decodes the percent escapes of a string, byte by byte.
---@param str string
---@return string
function M.decode(str)
  return (str:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

---The name that Neovim 0.11 and 0.12 give the buffer of a URI: a URI that is not of the file scheme is its own name.
---@param uri string
---@return string
local function to_fname(uri)
  local scheme = uri:match("^([a-zA-Z]+[a-zA-Z0-9.+-]*):.*") or error("URI must contain a scheme: " .. uri)
  if scheme ~= "file" then return uri end

  local fragment = uri:find("#")
  local path = M.decode(fragment and uri:sub(1, fragment - 1) or uri)

  if path:match("^file:/+[a-zA-Z]:") then return (path:gsub("^file:/+", ""):gsub("/", "\\")) end
  return (path:gsub("^file:/+", "/"))
end

---Gets the buffer of a URI, adding an unloaded one when there is none yet.
---@param uri string
---@return integer bufnr
function M.to_bufnr(uri)
  if vim.uri and vim.uri.to_buf then return vim.uri.to_buf(uri) end
  return vim.fn.bufadd(to_fname(uri))
end

return M
