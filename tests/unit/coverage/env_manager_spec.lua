-- Unit coverage of kulala.ui.env_manager: the environment file, the preview, and each picker it can open.
-- The picker plugins are doubles (tests/unit/coverage/pickers.lua); the environments come from a double of the parser.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Env = require("kulala.parser.env")
local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")
require("kulala.ui") -- loaded here, before the hermetic helper is installed for a test
local Pickers = require("unit.coverage.pickers")

describe("kulala.ui.env_manager", function()
  local snapshot, saved_options, saved_global, saved_data, saved_env
  local restore_pickers
  local manager
  local written

  local ENVS = {
    ["$schema"] = "schema",
    ["$shared"] = {},
    dev = { host = "dev.example" },
    prod = { host = "prod.example" },
  }

  -- The environments that a parse of the env files would load into the database.
  local function load_envs()
    stub(Env, "get_env", function()
      DB.update().http_client_env = vim.deepcopy(ENVS)
      return true
    end)
  end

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

  before_each(function()
    snapshot = assert:snapshot()
    written = {}
    saved_options = CONFIG.options
    CONFIG.options = vim.tbl_deep_extend("keep", vim.deepcopy(CONFIG.defaults), vim.deepcopy(CONFIG.defaults.ui))
    saved_global, saved_data = vim.deepcopy(DB.global_data), DB.data
    DB.data = nil
    saved_env = vim.g.kulala_selected_env
    vim.g.kulala_selected_env = nil

    stub(Fs, "get_current_buffer_dir", "/unit/proj")
    stub(Fs, "find_file_in_parent_dirs", "/unit/proj/http-client.env.json")
    stub(Fs, "write_json", function(path, data)
      table.insert(written, { path = path, data = data })
      return true
    end)
    load_envs()
  end)

  after_each(function()
    if restore_pickers then restore_pickers() end
    restore_pickers = nil
    snapshot:revert()
    CONFIG.options = saved_options
    DB.global_data, DB.data = saved_global, saved_data
    vim.g.kulala_selected_env = saved_env
  end)

  describe("with snacks.picker", function()
    local snacks

    before_each(function()
      snacks = Pickers.snacks(true)
      manager, restore_pickers = Pickers.load("kulala.ui.env_manager", { ["snacks.picker"] = snacks.module })
    end)

    it("opens a picker of the environments that previews each one and selects the one confirmed", function()
      manager.open()

      local spec = snacks.specs[1]
      assert.are.equal("Select Environment", spec.title)
      local labels = vim.tbl_map(function(item)
        return item.label
      end, spec.items)
      table.sort(labels)
      assert.are.same({ "dev", "prod" }, labels)

      local preview_buf = scratch()
      local dev_item
      for _, item in ipairs(spec.items) do
        if item.label == "dev" then dev_item = item end
      end
      spec.preview { picker = { layout = { wins = { preview = { buf = preview_buf } } } }, item = dev_item }
      assert.is_truthy(
        table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n"):find("dev.example", 1, true)
      )

      local closed = false
      local messages = printed()
      spec.confirm({
        close = function()
          closed = true
        end,
      }, { label = "prod" })
      assert.is_true(closed)
      assert.are.equal("prod", vim.g.kulala_selected_env)
      assert.are.same({ "Selected environment: prod" }, messages)
    end)

    it("creates the environment file when none is found and the user answers yes", function()
      stub(Fs, "find_file_in_parent_dirs", function()
        return nil
      end)
      stub(vim.fn, "confirm", 1)
      local messages = printed()

      manager.open()
      assert.are.same({ { path = "/unit/proj/http-client.env.json", data = vim.deepcopy(written[1].data) } }, written)
      assert.are.equal("/unit/proj/http-client.env.json", written[1].path)
      assert.are.same({ "Created env file: /unit/proj/http-client.env.json" }, messages)
      assert.are.equal(1, #snacks.specs)
    end)

    it("creates no file when the user answers no, and still opens the picker of the loaded environments", function()
      stub(Fs, "find_file_in_parent_dirs", function()
        return nil
      end)
      stub(vim.fn, "confirm", 2)

      manager.open()
      assert.are.same({}, written)
      assert.are.equal(1, #snacks.specs)
    end)

    it("logs that no environment exists and opens nothing when the file holds none", function()
      stub(Env, "get_env", function()
        DB.update().http_client_env = { ["$shared"] = {}, ["$schema"] = "schema" }
        return true
      end)
      local messages = printed()

      manager.open()
      assert.are.same({}, snacks.specs)
      assert.are.same({ "No environment found" }, messages)
    end)
  end)

  describe("with the selector, when snacks does not open the environments", function()
    local snacks

    before_each(function()
      snacks = Pickers.snacks(false)
      manager, restore_pickers = Pickers.load("kulala.ui.env_manager", { ["snacks.picker"] = snacks.module })
    end)

    it("offers the environments through vim.ui.select and selects the one chosen", function()
      local offered, prompt
      stub(vim.ui, "select", function(items, opts, on_choice)
        offered, prompt = items, opts.prompt
        on_choice("dev")
      end)

      manager.open()
      assert.are.equal("Select env", prompt)
      assert.are.equal(2, #offered)
      assert.are.equal("dev", vim.g.kulala_selected_env)
      assert.are.equal(0, #snacks.specs)
    end)
  end)

  describe("with fzf-lua", function()
    local fzf

    before_each(function()
      fzf = Pickers.fzf()
      manager, restore_pickers = Pickers.load("kulala.ui.env_manager", fzf.modules)
    end)

    it("hands the environment names to fzf and selects the one chosen", function()
      manager.open()
      local names = vim.deepcopy(fzf.entries)
      table.sort(names)
      assert.are.same({ "dev", "prod" }, names)
      assert.are.equal("Select env ", fzf.opts.prompt)

      fzf.opts.actions["default"] { "prod" }
      assert.are.equal("prod", vim.g.kulala_selected_env)
    end)

    it("selects nothing when fzf confirms without a choice", function()
      manager.open()
      fzf.opts.actions["default"] {}
      assert.is_nil(vim.g.kulala_selected_env)
    end)

    it("previews an environment in a buffer without numbers or wrapping", function()
      manager.open()
      local previewer_class = fzf.opts.previewer
      local buf = scratch()
      local instance = previewer_class:new({}, {}, nil)
      instance.winopts = { wrap = true, number = true }
      instance.get_tmp_buffer = function()
        return buf
      end
      local shown
      instance.set_preview_buf = function(_, b)
        shown = b
      end

      instance:populate_preview_buf("dev")
      assert.are.equal(buf, shown)
      assert.is_truthy(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("dev.example", 1, true))
      assert.are.same({ wrap = false, number = false }, instance:gen_winopts())
    end)
  end)

  describe("with telescope", function()
    local telescope

    before_each(function()
      telescope = Pickers.telescope()
      manager, restore_pickers = Pickers.load("kulala.ui.env_manager", telescope.modules)
    end)

    it("opens a finder of the environments that selects the highlighted one", function()
      manager.open()
      assert.is_true(telescope.found)
      assert.are.equal("Select Environment", telescope.spec.prompt_title)
      local names = vim.deepcopy(telescope.spec.finder.results)
      table.sort(names)
      assert.are.same({ "dev", "prod" }, names)

      telescope.selection = { value = "prod" }
      telescope.select_default()
      assert.are.equal("prod", vim.g.kulala_selected_env)
      assert.are.equal(1, #telescope.closed)
    end)

    it("does not select anything when the prompt has no highlighted entry", function()
      manager.open()
      telescope.selection = nil
      telescope.select_default()
      assert.is_nil(vim.g.kulala_selected_env)
    end)

    it("previews the highlighted environment in the preview buffer", function()
      manager.open()
      local buf = scratch()
      telescope.spec.previewer.define_preview({ state = { bufnr = buf } }, { value = "dev" })
      assert.is_truthy(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("dev.example", 1, true))
    end)
  end)

  describe("with neither snacks nor telescope nor fzf-lua", function()
    before_each(function()
      manager, restore_pickers = Pickers.load("kulala.ui.env_manager", {})
    end)

    it("uses vim.ui.select as the selector", function()
      local offered
      stub(vim.ui, "select", function(items, _, on_choice)
        offered = items
        on_choice("prod")
      end)

      manager.open()
      assert.are.equal(2, #offered)
      assert.are.equal("prod", vim.g.kulala_selected_env)
    end)
  end)
end)
