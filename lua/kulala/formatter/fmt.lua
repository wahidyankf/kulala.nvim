-- Formatter and converter using kulala-fmt (https://github.com/mistweaverco/kulala-fmt). The plugin builds it
-- with pnpm from the pinned fmt submodule, with the converter overlay in formatter/fmt-overlay applied to a build copy.
-- The submodule itself stays unchanged.

local Async = require("kulala.utils.async")
local Db = require("kulala.db")
local Float = require("kulala.ui.float")
local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")
local Shell = require("kulala.cmd.shell_utils")

local M = {}

local FMT_DIR = Fs.get_plugin_root_dir() .. "/../../fmt"
local OVERLAY_DIR = Fs.join_paths(Fs.get_plugin_root_dir(), "formatter", "fmt-overlay")
local FMT_BUILD_DIR = Fs.join_paths(Fs.get_plugin_tmp_dir(), "fmt") -- .cache/nvim/kulala/fmt
local FMT_CLI = Fs.join_paths(FMT_BUILD_DIR, "dist", "cli.cjs")
local GRAMMAR_DIR = Fs.join_paths(FMT_BUILD_DIR, "node_modules", "@mistweaverco", "tree-sitter-kulala")

local NODE_BIN = vim.fn.exepath("node")
local PNPM_BIN = vim.fn.exepath("pnpm")
local FMT_CMD = { NODE_BIN, FMT_CLI }

---Reads the converter overlay: every file the manifest lists, each checked against its recorded digest.
---The build copies exactly these bytes, so a file that differs from the manifest stops the build before it starts.
---@return table<string, string>|nil files relative path to contents
---@return string|nil reason why the overlay cannot be used
M.read_overlay = function()
  local manifest = Fs.read_json(Fs.join_paths(OVERLAY_DIR, "manifest.json"))
  local digests = type(manifest) == "table" and type(manifest.files) == "table" and manifest.files or nil
  if not digests or vim.tbl_isempty(digests) then return nil, "the overlay manifest lists no files" end

  local files = {}
  for relative, digest in pairs(digests) do
    local content = Fs.read_file(Fs.join_paths(OVERLAY_DIR, relative), true)
    if not content or vim.fn.sha256(content) ~= digest then
      return nil, "overlay file does not match its manifest: " .. relative
    end
    files[relative] = content
  end
  return files
end

---The module ABI of the running Node. The native grammar links against it, so a Node replaced at the same path
---has another ABI. scripts/fmt-identity.sh reads the same value with node -p.
---@return string|nil abi nil when Node does not report it
M.node_abi = function()
  local ok, result = pcall(function()
    return vim.system({ NODE_BIN, "-p", "process.versions.modules" }, { text = true }):wait()
  end)
  local abi = ok and result.code == 0 and vim.trim(result.stdout or "") or ""
  return abi ~= "" and abi or nil
end

---The identity of one build: the SHA-256 digests of the overlay manifest and the submodule package, and the path
---and module ABI of the Node that builds the native grammar, joined by newlines. scripts/fmt-identity.sh computes the
---same value, so the bootstrap build and the plugin check agree. A build made from another identity, or from no
---identity, is rebuilt. A legacy npm build never matches.
---@return string|nil identity nil when the build cannot start
---@return string|nil reason why there is no identity
M.build_identity = function()
  if NODE_BIN == "" or PNPM_BIN == "" then return nil, "node and pnpm must be on the PATH" end

  local _, overlay_reason = M.read_overlay()
  if overlay_reason then return nil, overlay_reason end

  local manifest = Fs.read_file(Fs.join_paths(OVERLAY_DIR, "manifest.json"))
  local package = Fs.read_file(Fs.join_paths(FMT_DIR, "package.json"))
  if not manifest or not package then return nil, "the fmt submodule or its overlay manifest is missing" end

  local abi = M.node_abi()
  if not abi then return nil, "node does not report its module ABI" end

  return vim.fn.sha256(table.concat({ vim.fn.sha256(manifest), vim.fn.sha256(package), NODE_BIN, abi }, "\n"))
end

---The directory that holds the Node headers of the running Node, for the native build. It is nil when that directory
---has none, so node-gyp finds the headers itself: a version-manager shim on the PATH points at no headers.
---@return string|nil
M.node_headers_dir = function()
  local ok, result = pcall(function()
    return vim.system({ NODE_BIN, "-p", "process.execPath" }, { text = true }):wait()
  end)
  local executable = ok and result.code == 0 and vim.trim(result.stdout or "") or ""
  if executable == "" then return nil end

  local prefix = vim.fs.dirname(vim.fs.dirname(executable))
  if not Fs.file_exists(Fs.join_paths(prefix, "include", "node", "common.gypi")) then return nil end
  return prefix
end

---Copies the verified overlay files over the build copy of the submodule.
---@return boolean|nil ok
---@return string|nil reason why the overlay was not copied
M.stage_overlay = function()
  local files, reason = M.read_overlay()
  if not files then return nil, reason end

  for relative, content in pairs(files) do
    local target = Fs.join_paths(FMT_BUILD_DIR, relative)
    Fs.ensure_dir_exists(vim.fs.dirname(target))
    if not Fs.write_file(target, content, false, true) then return nil, "could not write " .. relative end
  end
  return true
end

M.check_formatter = function(callback, wait)
  if vim.g.kulala_fmt_installing then return false end

  local identity, reason = M.build_identity()
  if not identity then
    Logger.error("Formatter is not ready: " .. reason, 1, { report = true })
    return false
  end

  Db.session.fmt_build_ver_repo = identity
  if Db.settings.fmt_build_ver_local == identity and Fs.file_exists(FMT_CLI) then return true end

  Logger.warn("Updating formatter...please wait")
  local progress = Float.create_progress_float("Updating formatter...")
  -- Probed here, before the build starts: the native build runs in a process callback, where vim.system():wait() and
  -- the file checks that node_headers_dir uses are not allowed.
  local headers = M.node_headers_dir()

  -- A failed step runs from a process callback, where the editor calls are not allowed: the state changes run on
  -- the main loop, as the success path's do.
  local function fail()
    vim.schedule(function()
      progress.hide()
      vim.g.kulala_fmt_installing = false
    end)
  end

  local co, cmd_install, cmd_native, cmd_build
  co = coroutine.create(function()
    vim.g.kulala_fmt_installing = true

    Fs.delete_dir(FMT_BUILD_DIR) -- a copy over an older build would keep the files that the new submodule removed
    Fs.copy_dir(FMT_DIR, FMT_BUILD_DIR)
    local staged, stage_reason = M.stage_overlay()
    if not staged then
      Logger.error("Formatter build stopped: " .. stage_reason, 1, { report = true })
      return fail()
    end

    cmd_install = Shell.run(
      { PNPM_BIN, "--dir", FMT_BUILD_DIR, "install", "--frozen-lockfile", "--ignore-scripts" },
      { err_msg = "Formatter install failed: ", on_error = fail },
      function()
        Async.co_resume(co)
      end
    )
    if not cmd_install then return fail() end
    Async.co_yield(co)

    -- The native grammar is the one build script the install skips; it is built here, against the headers of the
    -- running Node when it ships them.
    local native = { PNPM_BIN, "--dir", FMT_BUILD_DIR, "exec", "node-gyp", "rebuild", "--directory", GRAMMAR_DIR }
    if headers then vim.list_extend(native, { "--nodedir", headers }) end
    cmd_native = Shell.run(native, { err_msg = "Formatter native build failed: ", on_error = fail }, function()
      Async.co_resume(co)
    end)
    if not cmd_native then return fail() end
    Async.co_yield(co)

    cmd_build = Shell.run(
      { PNPM_BIN, "--dir", FMT_BUILD_DIR, "run", "build" },
      { err_msg = "Formatter build failed: ", on_error = fail },
      function()
        Async.co_resume(co)
      end
    )
    if not cmd_build then return fail() end
    Async.co_yield(co)

    Async.co_wrap(co, function()
      Db.settings:write { fmt_build_ver_local = identity }
      vim.g.kulala_fmt_installing = false
    end)

    if callback then callback() end
    progress.hide()
  end)

  Async.co_resume(co)

  -- Each step's exit callback starts the next step before its wait returns, so a waited step is followed by the next.
  if wait and cmd_install then cmd_install:wait() end
  if wait and cmd_native then cmd_native:wait() end
  if not cmd_build then return false end -- a step failed or could not start, so there is no build to wait for

  if wait then cmd_build:wait() end

  return false
end

M.format = function(text)
  --INFO: deprecated

  text = type(text) == "table" and text or { text }
  text = table.concat(text, "\n") .. "\n"

  local cmd = vim.list_extend(vim.deepcopy(FMT_CMD), { "format", "--stdin" })
  local result = Shell.run(cmd, { stdin = text, err_msg = "Formatter error: " })

  result = result and result:wait() or {}

  return result.code == 0 and result.stdout or text
end

---Converts from Postman/OpenAPI/Bruno to HTTP
---@param from string|nil "postman"|"openapi"|"bruno"
---@param path string|nil Path to the file to convert
M.convert = function(from, path)
  local status, check_result = xpcall(M.check_formatter, debug.traceback, nil, true)
  if not status then
    return Logger.error(("Errors updating formatter: %s"):format(check_result), 1, { report = true })
  end

  path = type(path) == "string" and path or vim.fn.expand("%:p")

  local ext = vim.fn.fnamemodify(path, ":e")
  local ft = ext:match("ya?ml") and "yaml" or ext:match("^bru") and "bruno"
  local cmd = vim.list_extend(vim.deepcopy(FMT_CMD), { "convert" })

  if ft == "bruno" then
    from = "bruno"
    path = vim.fn.isdirectory(path) == 1 and path or vim.fs.dirname(path)
  elseif ft == "yaml" then
    from = "openapi"
  end

  from = type(from) == "string" and from or "postman"

  vim.list_extend(cmd, { "--from", from, path })
  local result = Shell.run(cmd, { err_msg = "Formatter error: " })

  result = result and result:wait()
  if not result or result.stdout == "" then return end

  local out = result.stdout:gsub("\n", "")
  Logger.info(out)

  local file = table.remove(vim.split(out, " "))
  if vim.fn.filereadable(file) == 1 then vim.cmd.edit(file) end
end

return M
