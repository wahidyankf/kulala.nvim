local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local kulala = require("kulala")

local h = require("test_helper")
local percent_decode = require("kulala.utils.uri").decode

-- Real env files and real buffers. The picker and the confirm prompt are the only stubbed parts: they stand for the
-- user's answers. The curl command is the stubbed one.
local reverts = {}
local picker = {}

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

-- Presses a key in the current window, through the mappings the editor has.
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

-- The picker lists the items it is given. It answers with name, or cancels when name is nil.
local function answer_picker(name)
  table.insert(
    reverts,
    stub(vim.ui, "select", function(items, _, on_choice)
      picker.items = items
      local chosen
      for _, item in ipairs(items) do
        if item == name then chosen = item end
      end
      on_choice(chosen)
    end)
  )
end

describe("choosing request environments, integration", function()
  local curl, system, output, dir, saved_options

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    -- The keymap name uses the key e. The default prefix <leader>R is cleared, so the key is pressed as written.
    CONFIG.setup { default_env = "dev", debug = true, global_keymaps = true, global_keymaps_prefix = "" }
    DB.global_data.responses = {}
    vim.g.kulala_selected_env = nil
    picker = {}
    dir = vim.fn.tempname() .. "-environments"
  end)

  after_each(function()
    for i = #reverts, 1, -1 do
      reverts[i]:revert()
    end
    reverts = {}
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.fn.delete(dir, "rf")
  end)

  -- Writes the env file and the request document in the buffer folder, and opens the document.
  local function open_document(env, lines)
    if env then write_lines(dir .. "/api/http-client.env.json", { env }) end
    write_lines(dir .. "/api/test.http", lines or { "GET https://{{host}}/status" })
    vim.cmd.edit(dir .. "/api/test.http")
  end

  local function output_text()
    return table.concat(output.log, "\n")
  end

  -- @scenario specs/behaviours/editor-environments.feature: A request uses the chosen environment or the default when none is chosen
  it("runs the request against prod when the user has selected prod", function()
    open_document([[{"dev":{"host":"dev.example.com"},"prod":{"host":"prod.example.com"}}]])
    answer_picker("prod")
    press("e")

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no >= 1
    end)

    assert.are.same("https://prod.example.com/status", percent_decode(curl.requests[1]))
  end)

  -- @scenario specs/behaviours/editor-environments.feature: A request uses the chosen environment or the default when none is chosen
  it("runs the request against the default dev when no environment is chosen", function()
    open_document([[{"dev":{"host":"dev.example.com"},"prod":{"host":"prod.example.com"}}]])

    kulala.run()
    system:wait(3000, function()
      return curl.requests_no >= 1
    end)

    assert.are.same("https://dev.example.com/status", percent_decode(curl.requests[1]))
  end)

  -- @scenario specs/behaviours/editor-environments.feature: Selecting an environment by name confirms it in an info message
  it("shows the info message Selected environment: prod once prod is picked", function()
    open_document([[{"dev":{"host":"dev.example.com"},"prod":{"host":"prod.example.com"}}]])
    answer_picker("prod")

    press("e")

    assert.is_truthy(output_text():find("Selected environment: prod", 1, true))
  end)

  -- @scenario specs/behaviours/editor-environments.feature: The e key opens an environment picker when no name is given
  it("opens a picker that lists dev and prod when the e key is pressed", function()
    open_document([[{"dev":{"host":"dev.example.com"},"prod":{"host":"prod.example.com"}}]])
    answer_picker(nil)

    press("e")

    table.sort(picker.items)
    assert.are.same({ "dev", "prod" }, picker.items)
  end)

  -- @scenario specs/behaviours/editor-environments.feature: A missing env file prompts before one is created
  it("asks Create http-client.env.json? with Yes and No when no env file exists", function()
    local asked = {}
    table.insert(
      reverts,
      stub(vim.fn, "confirm", function(message, choices)
        table.insert(asked, { message, choices })
        return 2
      end)
    )
    open_document(nil)

    press("e")

    assert.are.same({ { "Create http-client.env.json?", "&Yes\n&No" } }, asked)
  end)

  -- @scenario specs/behaviours/editor-environments.feature: No environment loaded shows the error No environment found
  it("shows the error No environment found when the env file defines no environments", function()
    open_document("{}")
    answer_picker(nil)

    press("e")

    assert.is_truthy(output_text():find("No environment found", 1, true))
  end)
end)
