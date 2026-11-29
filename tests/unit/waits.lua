-- Condition-based waits for the unit specs. A wait returns as soon as its condition holds, so its timeout only bounds a
-- failure. The timeout is generous, so a slow run (LuaCov, a loaded host) never fails a passing test.
local M = {}

M.TIMEOUT = 5000 -- milliseconds

-- True once the condition holds, checked every 10 ms for up to M.TIMEOUT while the editor loop runs its events.
function M.holds(cond)
  return vim.wait(M.TIMEOUT, cond, 10)
end

-- Fails the test, with the message, unless the condition holds within M.TIMEOUT.
function M.until_true(cond, message)
  if not M.holds(cond) then error(message, 2) end
end

-- Runs the callbacks that the editor loop queued before this call. Neovim runs scheduled callbacks in order, so the
-- callback queued here runs after them, and the wait ends when it has run.
function M.drain()
  local ran = false
  vim.schedule(function()
    ran = true
  end)
  M.until_true(function()
    return ran
  end, "the editor loop did not run its queued callbacks")
end

return M
