-- Installs a test double. It loads nothing else, so every test level can require it without side effects.
local M = {}

---Replaces `target[key]` with a test double and returns the function that puts the previous value back. A spec that
---saves the previous value itself keeps its own restore step and ignores the result.
---@param target table
---@param key string
---@param double any
---@return fun() restore
function M.replace(target, key, double)
  local previous = target[key]
  target[key] = double
  return function()
    target[key] = previous
  end
end

---Reverts the luassert stub or spy that stands in place of `target[key]`.
---@param target table
---@param key string
function M.revert(target, key)
  target[key]:revert()
end

return M
