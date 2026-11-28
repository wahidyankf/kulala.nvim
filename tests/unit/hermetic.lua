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
-- The calls that stay allowed, and the reason for each, are listed in tests/unit/README.md.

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

return function(busted)
  busted.subscribe({ "file", "start" }, function(file)
    unit_file = type(file.name) == "string" and file.name:find(UNIT_DIR, 1, true) ~= nil
  end)

  busted.executors.before_each(function()
    if unit_file then install() end
  end)

  busted.executors.after_each(function()
    restore()
  end)

  return true -- busted asserts a truthy result from a helper
end
