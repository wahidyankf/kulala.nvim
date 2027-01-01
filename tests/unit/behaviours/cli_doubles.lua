-- Doubles for the CLI unit bindings (cli-run and cli-options; see tests/unit/README.md). The CLI entry point is
-- lua/cli/kulala_cli.lua: a spec requires it, which returns execute() and the host table of its file-system reads.
-- This helper names io and os because it is a helper, not a spec: it is the enforcement that stands in for them.
-- It replaces the output streams, print, os.exit, the host reads and the wait loop for one test, and reset() puts every
-- one back. The Kulala doubles of tests/unit/behaviours/doubles.lua stay in force (files, curl, prompts, clock).
--
-- os.exit does not return. It raises { cli_exit = code }, which run() catches, as the process would end there.

local D = require("unit.behaviours.doubles")
local replace = require("test_helper.replace").replace

-- Loaded before any test: the hermetic helper refuses a module read during a test, and some modules read the state
-- folder when they load.
require("cli.kulala_cli")
require("cli.config")
require("kulala.cmd.export")
require("kulala.formatter.fmt")
require("kulala.ui.utils")
require("kulala.logger")

local M = {
  out = {}, -- every text written to standard output, in order
  err = {}, -- every text written to standard error, in order
  waits = {}, -- the timeout of every vim.wait call, in milliseconds
  clock = 0, -- the fake time of the wait loop, in milliseconds
  replies = {}, -- pending replies of the asynchronous curl double: { due = ms, run = fn }
}

local saved_io, saved_os, saved_print, saved_host, saved_wait, saved_js, saved_arg, saved_set_parser
local saved_system, saved_editorconfig
local buffers_before

local function join(...)
  local parts = {}
  for i = 1, select("#", ...) do
    parts[i] = tostring((select(i, ...)))
  end
  return table.concat(parts)
end

-- Splits an absolute path into its directory and its file name.
local function split(path)
  local dir, name = path:match("^(.*)/([^/]+)$")
  return dir, name
end

-- The host reads, answered from the in-memory files of the Kulala double.
local function host_double()
  return {
    file_exists = function(path)
      return D.files[path] ~= nil
    end,
    is_dir = function(path)
      for file in pairs(D.files) do
        if file:sub(1, #path + 1) == path .. "/" then return true end
      end
      return false
    end,
    -- Only the pattern DIR/*.http is used by the CLI: the files directly in DIR, sorted as glob sorts them.
    glob = function(pattern)
      local dir = pattern:match("^(.*)/%*%.http$")
      local found = {}
      for file in pairs(D.files) do
        local parent, name = split(file)
        if parent == dir and name:match("%.http$") then table.insert(found, file) end
      end
      table.sort(found)
      return found
    end,
    -- Opens the file as a listed buffer named with its path, holding the in-memory text.
    edit = function(path)
      -- A buffer that a run deleted keeps its name until it is wiped, so the old one goes first.
      local old = vim.fn.bufnr(path)
      if old ~= -1 then vim.cmd(("silent! bwipeout! %d"):format(old)) end

      local buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(D.files[path] or "", "\n", { plain = true }))
      vim.api.nvim_buf_set_name(buf, path)
      vim.api.nvim_set_current_buf(buf)
    end,
  }
end

-- The curl double for the asynchronous runs: the reply of a URL is delivered when the fake clock reaches its due time.
local function async_curl(cmd, _, on_exit)
  local url = cmd[#cmd]
  local reply = D.replies[url] or D.replies["*"] or {}
  local delay = reply.delay or 0
  table.insert(D.sent, cmd)
  table.insert(D.events, "send: " .. url)

  local function deliver()
    local flags, previous = {}, nil
    for _, arg in ipairs(cmd) do
      if previous then flags[previous] = arg end
      previous = arg
    end
    if flags["-D"] then D.files[flags["-D"]] = reply.headers or "" end
    if flags["-o"] then D.files[flags["-o"]] = reply.body or "" end
    if on_exit then
      on_exit { code = reply.code or 0, stdout = reply.stats or '{ "response_code": 200 }', stderr = "", signal = 0 }
    end
  end

  if reply.never then return {} end
  table.insert(M.replies, { due = M.clock + delay, run = deliver })
  return {}
end

-- Runs every reply that is due. A reply may send the next request, which is due at once, so the loop runs until
-- none is.
local function run_due()
  local ran = true
  while ran do
    ran = false
    for i, pending in ipairs(M.replies) do
      if pending.due <= M.clock then
        table.remove(M.replies, i)
        pending.run()
        ran = true
        break
      end
    end
  end
end

-- vim.wait on a fake clock: the condition is tested at once and then every interval, as Neovim tests it. It returns
-- true when the condition holds, and false when the timeout passes first. No real time passes; the saved vim.wait
-- runs the loop's pending callbacks with a zero timeout.
local function fake_wait(timeout, cond, interval)
  interval = interval or 200
  table.insert(M.waits, timeout)
  local elapsed = 0
  while true do
    -- The queue runs its tasks as scheduled callbacks of the loop: a zero wait runs the callbacks that are pending.
    saved_wait(0)
    run_due()
    if not cond or cond() then return true end
    if elapsed >= timeout then return false end
    elapsed = elapsed + interval
    M.clock = M.clock + interval
  end
end

-- Replaces the output streams, print, os.exit, the host reads of the CLI, the JS install and the wait loop.
-- Replies run on the fake clock only when a test asks for the asynchronous curl double with use_clock().
function M.install()
  local CLI = require("cli.kulala_cli")
  M.out, M.err, M.waits, M.clock, M.replies = {}, {}, {}, 0, {}

  saved_io = { write = io.write, stderr = io.stderr }
  saved_os = { exit = os.exit }
  saved_print = print
  rawset(io, "write", function(...)
    table.insert(M.out, join(...))
  end)
  rawset(io, "stderr", {
    write = function(_, ...)
      table.insert(M.err, join(...))
    end,
  })
  rawset(os, "exit", function(code)
    error({ cli_exit = code or 0 }, 0)
  end)
  rawset(_G, "print", function(...)
    table.insert(M.out, join(...) .. "\n")
  end)

  saved_host = {}
  local host = host_double()
  for name, fn in pairs(host) do
    saved_host[name] = CLI.host[name]
    CLI.host[name] = fn
  end

  local JS = require("kulala.parser.scripts.engines.javascript")
  saved_js = JS.install_dependencies
  replace(JS, "install_dependencies", function()
    return true
  end)

  -- The editorconfig plugin reads .editorconfig files when a buffer gets a name: a file boundary, so it is switched
  -- off for the run.
  saved_editorconfig = vim.g.editorconfig
  vim.g.editorconfig = false

  -- Config.setup registers the treesitter parser from the state and data folders: a file boundary, so it is doubled.
  local Parser = require("kulala.config.parser")
  saved_set_parser = Parser.set_kulala_parser
  replace(Parser, "set_kulala_parser", function() end)

  -- The response view stamps the run with the clock: vim.fn.strftime reads it, so it reads the fixed clock of os.date.
  rawset(vim.fn, "strftime", function(fmt, time)
    return os.date(fmt, time)
  end)

  saved_arg = _G.arg
  buffers_before = vim.api.nvim_list_bufs()
end

-- Puts back what install() replaced, and deletes the buffers that the run opened.
function M.reset()
  M.restore_clock()
  local CLI = require("cli.kulala_cli")
  rawset(io, "write", saved_io.write)
  rawset(io, "stderr", saved_io.stderr)
  rawset(os, "exit", saved_os.exit)
  rawset(_G, "print", saved_print)
  for name, fn in pairs(saved_host) do
    CLI.host[name] = fn
  end
  require("kulala.parser.scripts.engines.javascript").install_dependencies = saved_js
  require("kulala.config.parser").set_kulala_parser = saved_set_parser
  rawset(_G, "arg", saved_arg)
  vim.g.editorconfig = saved_editorconfig
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if not vim.tbl_contains(buffers_before, buf) and vim.api.nvim_buf_is_valid(buf) then
      vim.cmd(("silent! bwipeout! %d"):format(buf))
    end
  end
  require("kulala.cmd").queue:reset()
  M.replies = {}
end

-- Makes the curl double asynchronous and the wait loop fake, for a test that needs time to pass between replies.
function M.use_clock()
  saved_system = vim.system
  rawset(vim, "system", async_curl)
  saved_wait = vim.wait
  rawset(vim, "wait", fake_wait)
end

function M.restore_clock()
  if saved_system then rawset(vim, "system", saved_system) end
  if saved_wait then rawset(vim, "wait", saved_wait) end
  saved_system, saved_wait = nil, nil
end

-- Runs the CLI entry point with an argument list, as the command line gives it, and returns what it printed.
-- status is the run's result (true when every request passed); exit is the status a process would end with.
function M.run(argv)
  local CLI = require("cli.kulala_cli")
  rawset(_G, "arg", argv)
  local ok, result = xpcall(CLI.execute, function(err)
    if type(err) == "table" then return err end
    return debug.traceback(tostring(err), 2)
  end, require("cli.config"))
  local exit

  if ok then
    exit = result and 0 or 1
  elseif type(result) == "table" and result.cli_exit ~= nil then
    exit = result.cli_exit
  else
    error(result, 0)
  end

  return {
    status = ok and result,
    exit = exit,
    out = table.concat(M.out),
    err = table.concat(M.err),
  }
end

return M
