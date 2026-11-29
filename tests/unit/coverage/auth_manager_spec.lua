-- Unit coverage of kulala.ui.auth_manager: the auth configurations of the environment file, their preview and their
-- commands, through each picker it can open. The file and the picker plugins are doubles.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Env = require("kulala.parser.env")
local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")
local Oauth = require("kulala.cmd.oauth")
local Pickers = require("unit.coverage.pickers")

describe("kulala.ui.auth_manager", function()
  local snapshot, saved_options, saved_global, saved_data, saved_env, saved_buffer
  local restore_pickers, manager
  local written, cmds, reopened
  local misses

  -- The public env file: two configurations under the default environment.
  local FILE = {
    ["$schema"] = "schema",
    dev = { Security = { Auth = { alpha = { client_id = "alpha-id" }, beta = { client_id = "beta-id" } } } },
  }

  -- Captures what the logger reports (info, warn and error) during the test, in order.
  local function printed()
    local messages = {}
    for _, level in ipairs { "info", "warn", "error" } do
      stub(Logger, level, function(message)
        table.insert(messages, message)
      end)
    end
    return messages
  end

  local function scratch()
    return vim.api.nvim_create_buf(false, true)
  end

  local function text_of(buf)
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  end

  -- A picker context double: records each close.
  local function context()
    local ctx = { closed = 0 }
    ctx.close = function()
      ctx.closed = ctx.closed + 1
    end
    return ctx
  end

  before_each(function()
    snapshot = assert:snapshot()
    written, cmds, reopened, misses = {}, {}, 0, 0
    saved_buffer = DB.current_buffer
    vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(false, true))
    DB.data = nil
    saved_options = CONFIG.options
    CONFIG.options = vim.tbl_deep_extend("keep", vim.deepcopy(CONFIG.defaults), vim.deepcopy(CONFIG.defaults.ui))
    saved_global, saved_data = vim.deepcopy(DB.global_data), DB.data
    DB.data = nil
    saved_env = vim.g.kulala_selected_env
    vim.g.kulala_selected_env = nil

    stub(Env, "get_env", function()
      DB.update().http_client_env = vim.deepcopy(FILE)
      return true
    end)
    stub(Fs, "get_current_buffer_dir", "/unit/proj")
    stub(Fs, "find_file_in_parent_dirs", function(name)
      return "/unit/proj/" .. name
    end)
    stub(Fs, "read_json", function()
      return vim.deepcopy(FILE)
    end)
    stub(Fs, "write_json", function(path, data)
      table.insert(written, { path = path, data = data })
      return true
    end)
    stub(vim, "cmd", function(command)
      table.insert(cmds, command)
    end)
    stub(Oauth, "auth_template", function()
      return { client_id = "new-id" }
    end)
  end)

  after_each(function()
    if restore_pickers then restore_pickers() end
    restore_pickers = nil
    snapshot:revert()
    CONFIG.options = saved_options
    DB.global_data, DB.data = saved_global, saved_data
    DB.current_buffer = saved_buffer
    vim.g.kulala_selected_env = saved_env
  end)

  -- Loads the manager with the given picker modules. The opening function is kept, and the commands that reopen the
  -- list are counted instead of opening it again.
  local function load(present)
    manager, restore_pickers = Pickers.load("kulala.ui.auth_manager", present)
    local open = manager.open_auth_config
    stub(manager, "open_auth_config", function()
      reopened = reopened + 1
    end)
    return open
  end

  describe("without a picker", function()
    it("logs that a picker is required and opens nothing", function()
      local open = load {}
      local messages = printed()

      open()
      assert.are.same({ "Telescope or Snacks is required for auth token management" }, messages)
    end)
  end)

  describe("with snacks.picker", function()
    local snacks
    local open

    before_each(function()
      snacks = Pickers.snacks(true)
      open = load { ["snacks.picker"] = snacks.module }
    end)

    it("lists the configurations of the current environment, newest name first", function()
      open()
      local spec = snacks.specs[1]
      assert.are.equal("Auth Configurations", spec.title)
      local names = vim.tbl_map(function(item)
        return item.text
      end, spec.items)
      assert.are.same({ "beta", "alpha" }, names)
    end)

    it("previews a configuration as Lua text in the preview buffer", function()
      open()
      local spec = snacks.specs[1]
      local buf = scratch()

      spec.preview {
        picker = { layout = { wins = { preview = { buf = buf } } } },
        item = { content = FILE.dev.Security.Auth.alpha },
      }
      assert.is_truthy(text_of(buf):find("alpha-id", 1, true))
      assert.are.equal("lua", vim.bo[buf].filetype)
    end)

    it("opens the file at a configuration when the list is confirmed", function()
      open()
      local spec = snacks.specs[1]
      local ctx = context()

      spec.confirm(ctx, { text = "alpha" })
      assert.are.equal(1, ctx.closed)
      assert.are.same({ 'edit +/"alpha": /unit/proj/http-client.env.json' }, cmds)
      assert.are.equal(0, reopened)
    end)

    it("opens the private file at a configuration with p", function()
      open()
      local spec = snacks.specs[1]
      local ctx = context()

      spec.actions.p(ctx, { text = "beta" })
      assert.are.same({ 'edit +/"beta": /unit/proj/http-client.private.env.json' }, cmds)
      assert.are.equal(1, ctx.closed)
    end)

    it("adds a configuration named at the prompt, from the auth template, and reopens the list", function()
      stub(vim.fn, "input", "gamma")
      local messages = printed()
      open()
      local snacks_spec = snacks.specs[1]
      local ctx = context()

      snacks_spec.actions.a(ctx, { text = "" })
      assert.are.same({ client_id = "new-id" }, written[1].data.dev.Security.Auth.gamma)
      assert.are.same({ "Added new Auth config: gamma" }, messages)
      assert.are.equal(1, ctx.closed)
      assert.are.equal(1, reopened)
    end)

    it("adds nothing when the prompt is left empty", function()
      stub(vim.fn, "input", "")
      open()

      snacks.specs[1].actions.a(context(), { text = "" })
      assert.are.same({}, written)
    end)

    it("removes a configuration after confirmation, and keeps it when the removal is refused", function()
      open()
      local spec = snacks.specs[1]

      stub(vim.fn, "confirm", 1)
      spec.actions.m(context(), { text = "alpha" })
      assert.is_nil(written[1].data.dev.Security.Auth.alpha)
      assert.is_not_nil(written[1].data.dev.Security.Auth.beta)

      stub(vim.fn, "confirm", 2)
      spec.actions.m(context(), { text = "beta" })
      assert.are.equal(1, #written)
    end)

    it("creates the env file when none exists and the user answers yes", function()
      stub(Fs, "find_file_in_parent_dirs", function(name)
        misses = misses + 1
        if misses == 1 then return nil end
        return "/unit/proj/" .. name
      end)
      stub(vim.fn, "confirm", 1)
      local messages = printed()

      open()
      assert.are.equal("/unit/proj/http-client.env.json", written[1].path)
      assert.are.same({ "Created env file: /unit/proj/http-client.env.json" }, messages)
      assert.are.equal(1, #snacks.specs)
    end)

    it("warns and opens nothing when there is no env file and the user answers no", function()
      stub(Fs, "find_file_in_parent_dirs", function()
        return nil
      end)
      stub(vim.fn, "confirm", 2)
      local messages = printed()

      open()
      assert.are.same({}, snacks.specs)
      assert.are.same({ "http-client.env.json not found" }, messages)
    end)
  end)

  describe("with telescope", function()
    local telescope
    local open

    before_each(function()
      telescope = Pickers.telescope()
      open = load(telescope.modules)
    end)

    it("opens a finder of the configurations with the commands mapped to their keys", function()
      open()
      assert.is_true(telescope.found)
      assert.are.equal("Auth Configurations", telescope.spec.results_title)
      local names = vim.deepcopy(telescope.spec.finder.results)
      table.sort(names)
      assert.are.same({ "alpha", "beta" }, names)
      for _, key in ipairs { "a", "e", "p", "m", "g", "f", "r" } do
        assert.is_not_nil(telescope.maps[key], "no mapping for " .. key)
      end
    end)

    it("edits the highlighted configuration when the selection is made", function()
      open()
      telescope.selection = { value = "alpha" }

      telescope.select_default()
      assert.are.same({ 'edit +/"alpha": /unit/proj/http-client.env.json' }, cmds)
      assert.are.equal(1, #telescope.closed)
      assert.are.equal(0, reopened)
    end)

    it("removes the highlighted configuration for the m mapping, then reopens the list", function()
      open()
      telescope.selection = { value = "beta" }
      stub(vim.fn, "confirm", 1)

      telescope.maps.m.fn()
      assert.is_nil(written[1].data.dev.Security.Auth.beta)
      assert.are.equal(1, reopened)
    end)

    it("previews the highlighted configuration", function()
      open()
      local buf = scratch()

      telescope.spec.previewer.define_preview({ state = { bufnr = buf } }, { value = "beta" })
      assert.is_truthy(text_of(buf):find("beta-id", 1, true))
    end)
  end)
end)
