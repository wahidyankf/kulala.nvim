-- End-to-end examples for specs/behaviours/editor-health.feature. The health report and the setup messages run in a child
-- Neovim process that loads the plugin from this checkout, so the report reads the real tools on the machine. A test that
-- needs a tool to be missing gives the child a PATH that holds only the tools it needs.
local cli = require("e2e.cli_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

local ROOT = vim.fn.fnamemodify(cli.CLI, ":h:h:h")

-- Runs :checkhealth kulala in a child Neovim and writes the report it shows to a file. The third argument is Lua code
-- the child runs after the plugin is on its runtime path, such as a setup call with a content type to check.
local HEALTH_PROBE = [[
local root, out, setup_code = _G.arg[1], _G.arg[2], _G.arg[3]
vim.opt.rtp:prepend(root)
if setup_code ~= "" then load(setup_code)() end
vim.cmd("checkhealth kulala")
vim.fn.writefile(vim.api.nvim_buf_get_lines(0, 0, -1, false), out)
]]

-- Opens an http file in a child Neovim with the plugin on its runtime path and no nvim-treesitter, and writes the
-- messages the child shows to a file.
local OPEN_PROBE = [[
local root, file, out = _G.arg[1], _G.arg[2], _G.arg[3]
vim.opt.rtp:prepend(root)
-- the user's site folder holds the parsers; without it no kulala_http parser is found, as on a machine without one
vim.opt.rtp:remove(vim.fn.stdpath("data") .. "/site")
require("kulala.config").setup({})
vim.cmd("edit " .. vim.fn.fnameescape(file))
vim.wait(1000, function() return false end)
vim.fn.writefile(vim.split(vim.api.nvim_exec2("messages", { output = true }).output, "\n"), out)
]]

---Writes a probe script into a new folder and returns its path.
local function write_probe(name, source)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile(vim.split(source, "\n", { plain = true }), dir .. "/" .. name)
  return dir .. "/" .. name, dir
end

---Runs the health check in a child process and returns the report as text.
---@param setup_code? string
---@param env? table<string, string> the environment of the child, such as a PATH
---@return string report, string folder
local function health_report(setup_code, env)
  local probe, dir = write_probe("health.lua", HEALTH_PROBE)
  local out = dir .. "/report.txt"
  local result = cli.run({ ROOT, out, setup_code or "" }, { cli = probe, env = env })
  assert.are.equal(0, result.code, result.text)
  return table.concat(vim.fn.readfile(out), "\n"), dir
end

describe("end-to-end: health check and setup messages", function()
  local folders = {}

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    for _, dir in ipairs(folders) do
      cli.cleanup(dir)
    end
    folders = {}
    helper.restore_log()
  end)

  -- @scenario specs/behaviours/editor-health.feature: Health report lists the operating system, Neovim and Kulala versions
  it("lists the operating system, the Neovim version and the Kulala version", function()
    local report, dir = health_report()
    folders[#folders + 1] = dir

    local version = vim.version()
    assert.is_truthy(report:find("{OS} " .. vim.uv.os_uname().sysname, 1, true), report)
    assert.is_truthy(
      report:find(("{Neovim} version %d.%d.%d"):format(version.major, version.minor, version.patch)),
      report
    )
    assert.is_truthy(report:find("{kulala.nvim} version " .. require("kulala.globals").VERSION, 1, true), report)
  end)

  -- @scenario specs/behaviours/editor-health.feature: Health report lists each tool with its version or as not found
  it("lists curl with its version and grpcurl as not found when only curl is on the PATH", function()
    local curl = vim.fn.exepath("curl")
    assert.is_truthy(curl ~= "", "curl is not installed on this machine")
    local bin = vim.fn.tempname()
    vim.fn.mkdir(bin, "p")
    folders[#folders + 1] = bin
    assert(vim.uv.fs_symlink(curl, bin .. "/curl"))
    local report, dir = health_report(nil, { PATH = bin })
    folders[#folders + 1] = dir

    assert.is_truthy(report:find("{cURL} found: ", 1, true), report)
    assert.is_truthy(report:find("(version: ", 1, true), report)
    assert.is_truthy(report:find("{gRPCurl} not found", 1, true), report)
  end)

  -- @scenario specs/behaviours/editor-health.feature: Health report warns about content types that have no formatter
  it("warns that a content type configured without a formatter has no formatter", function()
    local setup_code =
      [[require("kulala.config").setup({ contenttypes = { ["application/x-kulala-probe"] = { ft = "text" } } })]]
    local report, dir = health_report(setup_code)
    folders[#folders + 1] = dir

    assert.is_truthy(report:find("{application/x-kulala-probe} formatter not found", 1, true), report)
  end)

  -- @scenario specs/behaviours/editor-health.feature: Missing nvim-treesitter shows a warning about HTTP highlighting
  it("warns that nvim-treesitter is missing when an http buffer is opened", function()
    local probe, dir = write_probe("open.lua", OPEN_PROBE)
    folders[#folders + 1] = dir
    local http = dir .. "/request.http"
    vim.fn.writefile({ "GET https://api.example.com/status" }, http)
    local out = dir .. "/messages.txt"

    local result = cli.run({ ROOT, http, out }, { cli = probe })

    assert.are.equal(0, result.code, result.text)
    local shown = table.concat(vim.fn.readfile(out), "\n") .. result.text
    assert.is_truthy(shown:find("Nvim-treesitter not found", 1, true), shown)
    assert.is_truthy(shown:find("syntax highlighting", 1, true), shown)
  end)

  -- @scenario specs/behaviours/editor-health.feature: A window or buffer option that fails is named in an error
  it("names the window option that failed in an error when the result window opens", function()
    local server = helper.start_server { ["GET /ok"] = { status = 200, body = "ok" } }
    helper.fresh_state { ui = { win_opts = { wo = { kulala_probe_option = true } } } }
    local notices = helper.record_log()
    -- the window option is set when the result window opens, so the test starts with no result window open
    for _, win in ipairs(vim.fn.win_findbuf(vim.fn.bufnr(require("kulala.globals").UI_ID))) do
      vim.api.nvim_win_set_buf(win, vim.api.nvim_create_buf(true, false))
    end
    assert.are.same({}, vim.fn.win_findbuf(vim.fn.bufnr(require("kulala.globals").UI_ID)))
    local dir = helper.open_http_file { "GET " .. server.url("/ok") }
    local before = #require("kulala.db").global_data.responses

    kulala.run()
    helper.wait_for_response(before)

    ---@param notice kulala.test.Notice
    local found = vim.iter(notices):find(function(notice)
      return notice.message:find("Failed to set window option `kulala_probe_option`", 1, true) ~= nil
    end)
    assert.is_not_nil(found, "no notice named the failed option")
    assert.are.equal(vim.log.levels.ERROR, found.level)

    server.stop()
    helper.finish(nil, dir)
  end)

  -- @scenario specs/behaviours/editor-health.feature: Running a request before setup shows Kulala setup is not initialized
  it("shows Kulala setup is not initialized when a request runs before setup", function()
    local probe, dir = write_probe(
      "run_before_setup.lua",
      [[
local root, file = _G.arg[1], _G.arg[2]
vim.opt.rtp:prepend(root)
vim.cmd("edit " .. vim.fn.fnameescape(file))
require("kulala").run()
]]
    )
    folders[#folders + 1] = dir
    local http = dir .. "/request.http"
    vim.fn.writefile({ "GET https://api.example.com/status" }, http)

    local result = cli.run({ ROOT, http }, { cli = probe })

    assert.are.equal(0, result.code, result.text)
    assert.is_truthy(result.text:find("Kulala setup is not initialized. Check the config.", 1, true), result.text)
  end)
end)
