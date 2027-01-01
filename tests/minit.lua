#!/usr/bin/env -S nvim -l

-- Test entry point. It never downloads: every runtime it loads is a pinned copy that scripts/bootstrap.sh
-- placed under .tests. A missing piece stops the run with a message naming the bootstrap.

-- KULALA_COVERAGE=1 (scripts/unit.sh) measures line coverage with LuaCov. jit.off() must run before any plugin code
-- loads, because compiled traces skip the line hook. LuaCov starts below, once the busted path is set.
local coverage = vim.env.KULALA_COVERAGE == "1"
if coverage then jit.off() end

vim.env.LAZY_STDPATH = ".tests"
-- lazy.setup would otherwise run lazy.update() and fetch every plugin, which moves the pinned commits.
vim.env.LAZY_OFFLINE = "1"

local root = assert(vim.uv.cwd())
local tests = root .. "/.tests"

-- Each run gets its own cache and state homes, so runs that share a checkout never share request scripts, cached
-- files or settings. lazy.minit.setup points the stdpaths at .tests, so isolate_stdpaths() runs after it, and before
-- any kulala module loads. A run deletes its directory when busted returns; a run that exits early leaves it for the
-- next run, which deletes every run directory whose process has gone.
local runs = tests .. "/run"
local run_dir = runs .. "/" .. vim.uv.os_getpid() .. "-" .. vim.uv.hrtime()

-- kulala-fmt is large and only read here, so each run links its built copy. The JavaScript engine's bundle is small:
-- each run copies its dist folder, so a test that rebuilds the engine writes only into its own run.
local fmt_link = "/cache/nvim/kulala/fmt"
local js_dist = "/cache/nvim/kulala/scripts/build/dist"

local function remove_run(dir)
  vim.uv.fs_unlink(dir .. fmt_link) -- unlink first: a recursive delete must not follow a link into .tests
  vim.fn.delete(dir, "rf")
end

local function remove_stale_runs()
  local scan = vim.uv.fs_scandir(runs)
  if not scan then return end
  while true do
    local name, kind = vim.uv.fs_scandir_next(scan)
    if not name then break end
    local pid = tonumber(name:match("^(%d+)%-"))
    if kind == "directory" and pid and vim.uv.kill(pid, 0) ~= 0 then remove_run(runs .. "/" .. name) end
  end
end

local function isolate_stdpaths()
  vim.env.XDG_STATE_HOME = run_dir .. "/state"
  vim.env.XDG_CACHE_HOME = run_dir .. "/cache"
  vim.fn.mkdir(run_dir .. "/state/nvim/kulala", "p")
  vim.fn.mkdir(run_dir .. js_dist, "p")
  for name, kind in vim.fs.dir(tests .. js_dist) do
    if kind == "file" then vim.uv.fs_copyfile(tests .. js_dist .. "/" .. name, run_dir .. js_dist .. "/" .. name) end
  end
  vim.uv.fs_symlink(tests .. fmt_link, run_dir .. fmt_link)
  local source = io.open(tests .. "/state/nvim/kulala/settings.json", "r")
  if source then
    local text = source:read("*a")
    source:close()
    local copy = io.open(run_dir .. "/state/nvim/kulala/settings.json", "w")
    if copy then
      copy:write(text)
      copy:close()
    end
  end
end

remove_stale_runs()

local function exists(path)
  return vim.uv.fs_stat(path) ~= nil
end

local function missing(what)
  io.stderr:write("minit: missing " .. what .. "; run scripts/bootstrap.sh\n")
  os.exit(1)
end

local function read_json(path)
  local file = io.open(path, "r")
  if not file then return nil end
  local ok, value = pcall(vim.json.decode, file:read("*a"))
  file:close()
  return ok and value or nil
end

local function read_pins()
  local file = io.open(root .. "/scripts/tool-pins.conf", "r")
  if not file then
    missing("scripts/tool-pins.conf")
    return {} -- not reached: missing() exits
  end
  local pins = {}
  for line in file:lines() do
    local key, value = line:match("^([A-Z][A-Z0-9_]*)=(.*)$")
    if key then pins[key] = value end
  end
  file:close()
  return pins
end

local pins = read_pins()
local busted_version = pins.BUSTED_VERSION or missing("BUSTED_VERSION in scripts/tool-pins.conf")
local lua_env = tests .. "/tools/lua"
local lazy_dir = tests .. "/data/nvim/lazy/lazy.nvim"

-- Every pinned piece is checked before anything is loaded from it.
if not exists(lazy_dir .. "/lua/lazy/minit.lua") then missing("pinned lazy.nvim in .tests") end
if not exists(tests .. "/data/nvim/lazy/nvim-treesitter/lua/nvim-treesitter") then
  missing("pinned nvim-treesitter in .tests")
end
if not exists(lua_env .. "/lib/luarocks/rocks-5.1/busted/" .. busted_version) then
  missing("pinned busted " .. busted_version .. " in .tests/tools/lua")
end
if not exists(tests .. "/data/nvim/site/parser/kulala_http.so") then missing("kulala_http parser in .tests") end

-- The JS script engine is only used when its build matches the plugin; a mismatch means bootstrap has not run.
local js_version = (read_json(root .. "/lua/kulala/parser/scripts/engines/javascript/lib/package.json") or {}).version
local js_build = tests .. "/cache/nvim/kulala/scripts/build"
local settings = read_json(tests .. "/state/nvim/kulala/settings.json") or {}
if
  not js_version
  or settings.js_build_ver_local ~= js_version
  or not exists(js_build .. "/dist/pre_request.js")
  or not exists(js_build .. "/dist/post_request.js")
then
  missing("JS script engine build " .. tostring(js_version) .. " in .tests")
end

-- The formatter's kulala-fmt build must be the one the current overlay, fmt submodule and node give; bootstrap
-- builds it and records the same identity that scripts/fmt-identity.sh prints.
local fmt_identity_handle = io.popen("bash " .. root .. "/scripts/fmt-identity.sh")
local fmt_identity = fmt_identity_handle and fmt_identity_handle:read("*a") or ""
if fmt_identity_handle then fmt_identity_handle:close() end
fmt_identity = (fmt_identity:gsub("%s+$", ""))
if
  fmt_identity == ""
  or settings.fmt_build_ver_local ~= fmt_identity
  or not exists(tests .. "/cache/nvim/kulala/fmt/node_modules")
then
  missing("kulala-fmt build for the current overlay, submodule and node in .tests")
end

-- The kulala_http parser record must hold the version the tracked grammar declares; bootstrap records it. Without it
-- the plugin reinstalls the parser through nvim-treesitter main, which needs a newer Neovim than the pinned one.
local parser_version = ((read_json(root .. "/lua/tree-sitter/tree-sitter.json") or {}).metadata or {}).version
if not parser_version or settings.parser_ver ~= parser_version then
  missing("kulala_http parser version record in .tests")
end

-- busted and its rocks come from the pinned hererocks tree.
package.path = lua_env .. "/share/lua/5.1/?.lua;" .. lua_env .. "/share/lua/5.1/?/init.lua;" .. package.path
package.cpath = lua_env .. "/lib/lua/5.1/?.so;" .. package.cpath
if coverage then require("luacov") end -- starts the line hook; configuration is read from .luacov

vim.opt.rtp:prepend(lazy_dir)
vim.opt.rtp:append(root)
package.path = "./tests/?.lua;./tests/?/?.lua;" .. package.path

_G.DevTools = select(2, pcall(require, "log"))

require("lazy.minit").setup {
  headless = {
    process = false,
    log = false, -- show log messages
    task = false, -- show task start/end
    colors = true, -- use ansi colors
  },
  -- The repository is not a lazy spec: a dir spec would read its lazy.lua and register upstream kulala.nvim,
  -- which lazy then sets up mid-run (and would clone). The repository is on the runtime path above.
  spec = {
    { "nvim-treesitter/nvim-treesitter" },
  },
  install = { missing = false },
  rocks = { enabled = false },
  performance = { rtp = { paths = { root } } },
  lockfile = tests .. "/lazy-lock.json",
}

isolate_stdpaths()

-- Returns at once: the build above is current, so nothing is installed.
require("kulala.parser.scripts.engines.javascript").install_dependencies(true)

-- Each spec file under tests/unit/ runs hermetically. busted loads this helper for every run; it scopes itself.
table.insert(_G.arg, "--helper=tests/unit/hermetic.lua")
require("lazy.minit").busted.run()
remove_run(run_dir) -- reached only when busted returns, so a failing run keeps its directory for the next run to remove
if coverage then require("luacov.runner").shutdown() end -- busted exits on failure, and LuaCov saves then too
