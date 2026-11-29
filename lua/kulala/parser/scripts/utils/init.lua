local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")

local M = {}

M.clear_global = function(key_or_keys)
  local globals_fp = Fs.get_global_scripts_variables_file_path()
  local globals = Fs.read_json(globals_fp) or {}

  if not key_or_keys then
    globals = {}
  elseif type(key_or_keys) == "table" then
    for _, key in ipairs(key_or_keys) do
      globals[key] = nil
    end
  elseif type(key_or_keys) == "string" then
    globals[key_or_keys] = nil
  end

  Fs.write_json(globals_fp, globals)
  local cleared = type(key_or_keys) == "table" and table.concat(key_or_keys, ", ") or (key_or_keys or "all")
  Logger.info("Cleared global variables: " .. cleared)
end

---Splits one phase of a request into its scripts, in the order they are written.
---A file's position is the number of inline lines written before it. Without a position the phase's priority decides:
---files run before the inline lines when it is "files", and after them otherwise.
---@param data ScriptData
---@return table[] segments -- { inline = string[] } or { file = string }, in run order
M.segments = function(data)
  local inline = data.inline or {}
  local segments, done = {}, 0

  local function add_inline(upto)
    local lines = vim.list_slice(inline, done + 1, upto)
    if #lines > 0 then table.insert(segments, { inline = lines }) end
    done = math.max(done, upto)
  end

  for i, file in ipairs(data.files) do
    add_inline(data.positions and data.positions[i] or (data.priority == "inline" and #inline or 0))
    table.insert(segments, { file = file })
  end
  add_inline(#inline)

  return segments
end

return M
