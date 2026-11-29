-- Hermetic unit-test helper (contract C21; Lua stack standard, Hermetic Unit Tests).
--
-- tests/minit.lua passes this file to busted with --helper. busted calls the function it returns with its API, and that
-- function registers a root before_each and after_each. They wrap every test of a spec file under tests/unit/ and do
-- nothing for any other file.
--
-- Before each test, every call in the lists below is replaced by a stub that raises an error. The message begins with
-- "hermetic unit test:" and names the call. After each test every replaced value is put back, so busted, luassert and
-- LuaCov keep the real functions. A spec that needs a banned call installs its own double in before_each or in the
-- test; the double then replaces the stub for that test, and the restore here returns the real function afterwards.
--
-- A callback that vim.schedule or vim.defer_fn queues during a test is recorded. If it raises an error, the test fails with
-- that error. A callback still queued when the test ends is dropped, so it never runs in a later test.
--
-- Before each test the plugin's request history goes back to its start values (see reset_plugin_state), so no spec
-- resets it by hand. The calls that stay allowed, and the reason for each, are listed in tests/unit/README.md.

local PREFIX = "hermetic unit test: "
local UNIT_DIR = "tests/unit/"
local HINT = " is not allowed in a unit test; inject a test double (see tests/unit/README.md)"

-- Modules that reach the network, the file system or a process. A require of one of them, or of a submodule, fails.
local BANNED_MODULES = { "socket", "ssl", "lfs", "posix", "cURL", "system" }

-- vim.fn functions that read or write the file system, start a process, read the environment or read the clock.
local VIM_FN = {
  "system",
  "systemlist",
  "jobstart",
  "readfile",
  "writefile",
  "filereadable",
  "filewritable",
  "isdirectory",
  "mkdir",
  "delete",
  "rename",
  "getenv",
  "setenv",
  "tempname",
  "glob",
  "globpath",
  "executable",
  "exepath",
  "stdpath",
  "hostname",
  "localtime",
  "strftime",
  "readdir",
  "getftime",
  "getfsize",
  "getftype",
}

-- vim.uv (also vim.loop) calls for sockets, processes, the environment, the clock and the working
-- directory. Every fs_* function is banned as well; uv_names() collects them.
local UV_OTHER = {
  "spawn",
  "new_tcp",
  "new_pipe",
  "new_udp",
  "getaddrinfo",
  "getnameinfo",
  "os_getenv",
  "os_setenv",
  "os_unsetenv",
  "os_homedir",
  "os_tmpdir",
  "os_uname",
  "os_gethostname",
  "hrtime",
  "gettimeofday",
  "clock_gettime",
  "now",
  "sleep",
  "cwd",
  "chdir",
}

local saved = {}
local unit_file = false

-- Records the value a key holds now, then sets the key. restore() puts the recorded values back in reverse order.
local function replace(owner, key, value)
  saved[#saved + 1] = { owner = owner, key = key, value = rawget(owner, key) }
  rawset(owner, key, value)
end

local function fail(label)
  return function()
    error(PREFIX .. label .. HINT, 0)
  end
end

local function env_proxy()
  local function reject(_, key)
    error(PREFIX .. "vim.env[" .. tostring(key) .. "]" .. HINT, 0)
  end
  return setmetatable({}, { __index = reject, __newindex = reject })
end

local function uv_names()
  local names = vim.list_extend({}, UV_OTHER)
  for key in pairs(vim.uv) do
    if type(key) == "string" and key:sub(1, 3) == "fs_" then names[#names + 1] = key end
  end
  return names
end

-- Loading a module stays allowed. Neovim's loader finds and reads the Lua source of the code under test through vim.uv,
-- so for this one call the vim.uv stubs give way to the original functions. Banned module names are refused earlier.
local function load_module(real_require, name, ...)
  local lifted = {}
  for _, entry in ipairs(saved) do
    if entry.owner == vim.uv then
      lifted[#lifted + 1] = { key = entry.key, stub = rawget(vim.uv, entry.key) }
      rawset(vim.uv, entry.key, entry.value)
    end
  end

  local results = { pcall(real_require, name, ...) }

  for _, entry in ipairs(lifted) do
    rawset(vim.uv, entry.key, entry.stub)
  end
  if not results[1] then error(results[2], 0) end
  return unpack(results, 2)
end

-- Scheduled callbacks. vim.schedule queues its callback on the event loop; vim.defer_fn does the same when its timer fires.
-- While a unit test runs, each queued callback is recorded here, and an error it raises is kept rather than printed by
-- Neovim. settle() ends the test: it gives the queued callbacks a short wait, closes the timers still running, and drops
-- the callbacks that have not run, so none runs in a later test. The test then fails with the first recorded error.
local SETTLE_MS = 5000 -- the longest wait for the queued callbacks at the end of a test; a passing test returns at once
local queued = {} -- callbacks not run yet: { fn = function, live = boolean }
local timers = {} -- timers that vim.defer_fn started
local failures = {} -- the errors that callbacks raised in the current test
local current_test = "" -- the name of the test that runs, for the failure message
local real_schedule, real_defer_fn

local function run_queued(entry)
  if not entry.live then return end -- dropped when its test ended
  entry.live = false
  for i, waiting in ipairs(queued) do
    if waiting == entry then
      table.remove(queued, i)
      break
    end
  end
  local ok, err = xpcall(entry.fn, debug.traceback)
  if not ok then failures[#failures + 1] = { error = tostring(err), origin = entry.origin } end
end

local function guarded_schedule(fn)
  local entry = { fn = fn, live = true, origin = debug.traceback("", 2) }
  queued[#queued + 1] = entry
  real_schedule(function()
    run_queued(entry)
  end)
end

local function guarded_defer_fn(fn, timeout)
  local timer = real_defer_fn(fn, timeout)
  timers[#timers + 1] = timer
  return timer
end

-- The first n lines of a text.
local function head(text, n)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = line
    if #lines == n then break end
  end
  return table.concat(lines, "\n")
end

local function queue_empty()
  return #queued == 0
end

-- Ends the scheduled work of the test. Returns the failure message that names the first recorded error, or nil.
-- A test that queues work waits for it in its own body, while its doubles are installed; this wait is only a last chance.
local function settle()
  if #queued > 0 then vim.wait(SETTLE_MS, queue_empty, 5) end
  local dropped, running = queued, timers
  queued, timers = {}, {}
  for _, entry in ipairs(dropped) do
    entry.live = false
  end
  for _, timer in ipairs(running) do
    if not timer:is_closing() then timer:close() end
  end
  if #failures == 0 then return nil end
  local count, first = #failures, failures[1]
  local message = PREFIX .. "a vim.schedule callback raised an error in '" .. current_test .. "'"
  if count > 1 then message = message .. " (" .. count .. " errors, the first shown)" end
  message = message .. ": " .. head(first.error, 6) .. "\nqueued at:\n" .. head(first.origin, 6)
  failures = {}
  return message
end

local function install()
  local function each(owner, owner_name, names)
    for _, name in ipairs(names) do
      replace(owner, name, fail(owner_name .. "." .. name))
    end
  end

  each(io, "io", { "open", "popen", "lines", "tmpfile" })
  each(os, "os", { "execute", "getenv", "remove", "rename", "tmpname", "time", "clock", "date" })
  each(math, "math", { "random", "randomseed" })
  each(vim.fn, "vim.fn", VIM_FN)
  each(vim.uv, "vim.uv", uv_names())
  replace(vim, "system", fail("vim.system"))
  replace(vim, "env", env_proxy())
  real_schedule, real_defer_fn = vim.schedule, vim.defer_fn
  failures = {}
  replace(vim, "schedule", guarded_schedule)
  replace(vim, "defer_fn", guarded_defer_fn)

  local real_require = require
  replace(_G, "require", function(name, ...)
    for _, banned in ipairs(BANNED_MODULES) do
      if name == banned or name:sub(1, #banned + 1) == banned .. "." then
        error(PREFIX .. "require('" .. name .. "')" .. HINT, 0)
      end
    end
    return load_module(real_require, name, ...)
  end)
end

local function restore()
  for i = #saved, 1, -1 do
    local entry = saved[i]
    rawset(entry.owner, entry.key, entry.value)
  end
  saved = {}
end

-- The result window shows its news footer in a buffer of its own, named kulala://news_footer. Closing the window does not
-- delete that buffer, and DOUBLES.reset deletes only the buffers a run created. So a test that shows the window would leave
-- the footer for a later test, which would then see it. After each unit test the footer buffer is deleted.
local NEWS_FOOTER = "kulala://news_footer"

local function close_news_footer()
  local buf = vim.fn.bufnr(NEWS_FOOTER)
  if buf > 0 then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
end

-- The plugin keeps its request history in the global_data of kulala.db. A test that changes it would reach the next test,
-- so before each test the fields that a test may change go back to their start values. A module that no test has loaded
-- holds no state, so there is nothing to reset. This runs before install(), so no stub is in place.
local function reset_plugin_state()
  local db = package.loaded["kulala.db"]
  if not db then return end
  db.global_data.responses = {}
  db.global_data.current_response_pos = 0
  db.global_data.previous_response_pos = 0
  db.global_data.replay = nil
end

return function(busted)
  busted.subscribe({ "file", "start" }, function(file)
    unit_file = type(file.name) == "string" and file.name:find(UNIT_DIR, 1, true) ~= nil
  end)

  busted.subscribe({ "test", "start" }, function(test)
    current_test = type(test.name) == "string" and test.name or ""
  end)

  busted.executors.before_each(function()
    if unit_file then
      reset_plugin_state()
      install()
    end
  end)

  busted.executors.after_each(function()
    local ok, message = pcall(settle)
    restore()
    if unit_file then close_news_footer() end
    if not ok then error(message, 0) end
    if message then error(message, 0) end
  end)

  return true -- busted asserts a truthy result from a helper
end
