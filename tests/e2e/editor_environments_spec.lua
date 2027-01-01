-- End-to-end examples for specs/behaviours/editor-environments.feature. The environment file is a real file in the folder of
-- the http file, read by the plugin. The e key opens the real environment selector of this Neovim, and the test types the
-- answer into it, as the user does. The Create env file question is asked with the real confirm.
local helper = require("e2e.helper")
local replace = require("test_helper.replace").replace

local ENV_FILE = "http-client.env.json"
local ENVIRONMENTS = '{"dev": {"host": "dev.example.test"}, "prod": {"host": "prod.example.test"}}'

-- Types keys in the current window, as the user does. The leader key then e opens the environment selector.
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

-- Records each question the plugin asks with vim.fn.confirm and still asks it.
local original_confirm = vim.fn.confirm
local asked = {}

local function record_confirm()
  asked = {}
  replace(vim.fn, "confirm", function(message, choices, ...)
    asked[#asked + 1] = { message = message, choices = choices }
    return original_confirm(message, choices, ...)
  end)
end

-- Records the items the selector offers, and still shows them. vim.ui is a plain table that the editor replaces, so the
-- selector is swapped with rawset.
local original_select = vim.ui.select
local offered = {}

local function record_selector()
  offered = {}
  rawset(vim.ui, "select", function(items, opts, on_choice)
    offered = vim.deepcopy(items)
    return original_select(items, opts, on_choice)
  end)
end

describe("end-to-end: choosing request environments", function()
  local scratch

  before_each(function()
    helper.fresh_state { global_keymaps = true }
  end)

  after_each(function()
    vim.fn.confirm = original_confirm
    rawset(vim.ui, "select", original_select)
    helper.restore_log()
    helper.finish(nil, scratch)
    scratch = nil
    vim.g.kulala_selected_env = nil
  end)

  -- @scenario specs/behaviours/editor-environments.feature: Selecting an environment by name confirms it in an info message
  it("confirms the selected environment prod in an info message", function()
    local notices = helper.record_log()
    scratch = helper.open_http_file { "GET http://127.0.0.1:1/status" }
    vim.fn.writefile({ ENVIRONMENTS }, scratch .. "/" .. ENV_FILE)
    -- the selector lists the environments in no fixed order, so the user's answer is the number that names prod
    rawset(vim.ui, "select", function(items, opts, on_choice)
      local index = vim.iter(ipairs(items)):find(function(_, name)
        return name == "prod"
      end)
      vim.api.nvim_feedkeys(tostring(index) .. "\r", "t", false)
      return original_select(items, opts, on_choice)
    end)

    press("<leader>Re")

    ---@param notice kulala.test.Notice
    local found = vim.iter(notices):find(function(notice)
      return notice.message == "Selected environment: prod"
    end)
    assert.is_not_nil(found, "no info message named the environment prod")
    assert.are.equal(vim.log.levels.INFO, found.level)
    assert.are.equal("prod", vim.g.kulala_selected_env)
  end)

  -- @scenario specs/behaviours/editor-environments.feature: The e key opens an environment picker when no name is given
  it("opens a picker that lists the environments dev and prod", function()
    record_selector()
    scratch = helper.open_http_file { "GET http://127.0.0.1:1/status" }
    vim.fn.writefile({ ENVIRONMENTS }, scratch .. "/" .. ENV_FILE)

    press("<leader>Re\27") -- the user cancels the picker after reading it

    table.sort(offered)
    assert.are.same({ "dev", "prod" }, offered)
  end)

  -- @scenario specs/behaviours/editor-environments.feature: A missing env file prompts before one is created
  it("asks before creating a missing env file, with the choices Yes and No", function()
    record_confirm()
    scratch = helper.open_http_file { "GET http://127.0.0.1:1/status" }
    assert.is_nil(vim.uv.fs_stat(scratch .. "/" .. ENV_FILE), "the env file exists before the test")

    press("<leader>Re\27")

    helper.wait_for("the env file question", function()
      return #asked > 0
    end)
    assert.are.equal("Create " .. ENV_FILE .. "?", asked[1].message)
    assert.are.equal("&Yes\n&No", asked[1].choices)
    -- the default answer in this headless Neovim is Yes, so the file is written in the folder of the http file
    assert.is_not_nil(vim.uv.fs_stat(scratch .. "/" .. ENV_FILE), "the env file was not created")
  end)

  -- @scenario specs/behaviours/editor-environments.feature: No environment loaded shows the error No environment found
  it("shows the error No environment found when the env file defines no environments", function()
    local notices = helper.record_log()
    scratch = helper.open_http_file { "GET http://127.0.0.1:1/status" }
    vim.fn.writefile({ "{}" }, scratch .. "/" .. ENV_FILE)

    press("<leader>Re\27")

    ---@param notice kulala.test.Notice
    local found = vim.iter(notices):find(function(notice)
      return notice.message == "No environment found"
    end)
    assert.is_not_nil(found, "the error No environment found was not shown")
    assert.are.equal(vim.log.levels.ERROR, found.level)
  end)
end)
