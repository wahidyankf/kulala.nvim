local Config = require("kulala.config")
local Fs = require("kulala.utils.fs")
local Globals = require("kulala.globals")

local M = {}

local Health

local function check_executable(name, path)
  if Fs.command_exists(path) then
    path = Fs.command_path(path)

    local completed = vim.system({ path, "--version" }, { text = true }):wait()
    local version = #completed.stdout > 0 and completed.stdout or completed.stderr
    version = version and version:match("%sv?([%d%.]+)%s*") or "unknown"

    Health.ok(("{%s} found: %s (version: %s)"):format(name, path, version))
  else
    Health.error(string.format("{%s} not found", name))
  end
end

M.check = function(health)
  Health = health or vim.health
  local config = Config.get()

  Health.start("System:")

  Health.info("{OS} " .. vim.uv.os_uname().sysname .. " " .. vim.uv.os_uname().release)
  Health.info("{Neovim} version " .. vim.version().major .. "." .. vim.version().minor .. "." .. vim.version().patch)
  Health.info("{kulala.nvim} version " .. Globals.VERSION)

  Health.start("Tools:")

  check_executable("cURL", config.curl_path)
  check_executable("gRPCurl", config.grpcurl_path)
  check_executable("websocat", config.websocat_path)
  check_executable("openssl", config.openssl_path)
  check_executable("PNPM", "pnpm")

  Health.start("Formatters:")

  for format_type, cfg in pairs(config.contenttypes) do
    local formatter = type(cfg) == "string" and config.contenttypes[cfg] or cfg
    local cmd = formatter and formatter.formatter

    if not cmd or (type(cmd) == "table" and vim.fn.executable(cmd[1]) == 0) then
      Health.warn(("{%s} formatter not found"):format(format_type))
    else
      if type(cmd) == "function" then cmd = { debug.getinfo(cmd, "S").source } end
      Health.ok(("{%s} formatter: %s"):format(format_type, table.concat(cmd, " ")))
    end
  end
end

return M
