-- Helpers for the CLI part of the end-to-end level. The CLI runs as its own Neovim process, as a shell runs it: the test
-- starts lua/cli/kulala_cli.lua with vim.system and reads what the process prints and the status it exits with. The test
-- waits with the event loop running, so the loopback server that the test starts can answer the child's curl.
local helper = require("e2e.helper")

local M = {}

-- The repository root, found from this file: tests/e2e/cli_helper.lua sits two folders below it.
local ROOT =
  vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
M.CLI = ROOT .. "/lua/cli/kulala_cli.lua"

---Removes the colour codes of a run, so a test reads the text a user reads.
---@param text string
---@return string
function M.plain(text)
  return (text:gsub("\27%[[%d;]*m", ""))
end

---Writes files into a new scratch folder. The keys are paths relative to the folder; a value is a list of lines.
---@param files table<string, string[]>
---@return string the folder, which M.finish removes
function M.scratch(files)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  for name, lines in pairs(files) do
    local path = dir .. "/" .. name
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines, path)
  end
  return dir
end

---Starts the CLI with the given arguments as a separate Neovim process. The run is read with M.finish.
---@param args string[] the command-line arguments, as a user types them
---@param opts? { cwd?: string, env?: table<string, string>, cli?: string } cli names another kulala_cli.lua file
---@return table run
function M.start(args, opts)
  opts = opts or {}
  local cmd = { vim.v.progpath, "--headless", "-l", opts.cli or M.CLI }
  vim.list_extend(cmd, args)
  local run = { done = false }
  run.process = vim.system(cmd, {
    cwd = opts.cwd,
    env = opts.env,
    text = true,
    timeout = 120000,
  }, function(out)
    run.exit = out.code
    run.stdout = out.stdout or ""
    run.stderr = out.stderr or ""
    run.done = true
  end)
  return run
end

---Waits until the CLI process has exited, pumping the event loop, and returns its status and output.
---@param run table the value from M.start
---@param timeout_ms? integer
---@return { code: integer, stdout: string, stderr: string, text: string } result text is stdout and stderr, colour removed
function M.finish(run, timeout_ms)
  helper.wait_for("the kulala_cli process to exit", function()
    return run.done
  end, timeout_ms or 60000)
  local stdout, stderr = M.plain(run.stdout), M.plain(run.stderr)
  return { code = run.exit, stdout = stdout, stderr = stderr, text = stdout .. stderr, raw = run.stdout }
end

---Starts the CLI and waits for it to exit.
---@param args string[]
---@param opts? table the options of M.start
---@param timeout_ms? integer
---@return table result the value from M.finish
function M.run(args, opts, timeout_ms)
  return M.finish(M.start(args, opts), timeout_ms)
end

---Removes a scratch folder.
---@param dir? string
function M.cleanup(dir)
  if dir then vim.fn.delete(dir, "rf") end
end

---Returns the lines of a request list, one table row per line, for checking the table the list option prints.
---@param text string
---@return string[]
function M.lines(text)
  return vim.split(text, "\n", { plain = true })
end

return M
