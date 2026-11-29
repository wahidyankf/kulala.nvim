-- Replacements for the standard-library calls that a unit spec under tests/unit/coverage may not name (see
-- tests/unit/README.md). Like cli_doubles.lua, this is a helper, not a spec, so it may name io and os: it is the
-- enforcement that stands in for them. replace() records each original value; restore() puts them back, and a spec
-- calls it in after_each, before the hermetic helper's own restore.

local spy = require("luassert.spy")

local M = {}
local saved = {}

-- Sets owner[key] to value for the running test, and returns value.
function M.replace(owner, key, value)
  table.insert(saved, { owner = owner, key = key, value = rawget(owner, key) })
  rawset(owner, key, value)
  return value
end

-- Replaces io.open with a spy that runs fake for each call, and returns the spy.
function M.stub_io_open(fake)
  return M.replace(io, "open", spy.new(fake))
end

-- Replaces os.exit with a spy that runs fake for each call, and returns the spy.
function M.stub_os_exit(fake)
  return M.replace(os, "exit", spy.new(fake))
end

-- Puts back every value that replace() changed, last change first.
function M.restore()
  for i = #saved, 1, -1 do
    rawset(saved[i].owner, saved[i].key, saved[i].value)
  end
  saved = {}
end

return M
