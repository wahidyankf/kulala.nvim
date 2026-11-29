-- Unit binding for editor-environments.feature.
-- Behaviour unit specs. Hermetic: every boundary is a double for one test (see tests/unit/README.md).
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local Kulala = require("kulala")

-- The doubles of the current test. after_each puts each back, in reverse order.
local reverts = {}

local function swap(owner, key, replacement)
  reverts[#reverts + 1] = stub(owner, key, replacement)
end

-- The env file the buffer folder holds. The doubles keep its JSON in memory.
local ENV_FILE = "/ws/http/http-client.env.json"

local function write_env_file(envs)
  D.files[ENV_FILE] = vim.json.encode(envs)
end

local DEV_PROD = {
  dev = { host = "dev.example.com" },
  prod = { host = "prod.example.com" },
}

-- What the picker showed on its last open, and the choice it was given.
local picker = {}

-- Stands for the picker: it records the items it lists, then chooses name, or nothing when name is nil.
local function answer_picker(name)
  swap(vim.ui, "select", function(items, _, on_choice)
    picker.items = items
    local chosen
    for _, item in ipairs(items) do
      if item == name then chosen = item end
    end
    on_choice(chosen)
  end)
end

-- The user chooses an environment in the picker that the e key opens.
local function pick_env(name)
  answer_picker(name)
  Kulala.set_selected_env()
end

local function message_shown(text)
  return vim.iter(D.messages):any(function(m)
    return m == text
  end)
end

describe("editor environments", function()
  before_each(function()
    D.install()
    CONFIG.get().initialized = true
    picker = {}
  end)

  after_each(function()
    for i = #reverts, 1, -1 do
      reverts[i]:revert()
    end
    reverts = {}
    D.reset()
  end)

  -- @scenario specs/behaviours/editor-environments.feature: A request uses the chosen environment or the default when none is chosen
  it("runs the request against prod when the user has selected prod", function()
    write_env_file(DEV_PROD)
    CONFIG.get().default_env = "dev"
    pick_env("prod")

    local res = D.run { "GET https://{{host}}/status" }

    assert.are.same("https://prod.example.com/status", D.url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/editor-environments.feature: A request uses the chosen environment or the default when none is chosen
  it("runs the request against the default dev when no environment is chosen", function()
    write_env_file(DEV_PROD)
    CONFIG.get().default_env = "dev"
    vim.g.kulala_selected_env = nil

    local res = D.run { "GET https://{{host}}/status" }

    assert.are.same("https://dev.example.com/status", D.url_of(res.sent[1]))
  end)

  -- @scenario specs/behaviours/editor-environments.feature: Selecting an environment by name confirms it in an info message
  it("shows the info message Selected environment: prod once prod is picked", function()
    write_env_file(DEV_PROD)

    pick_env("prod")

    assert.is_true(message_shown("Selected environment: prod"))
    assert.are.equal("prod", vim.g.kulala_selected_env)
  end)

  -- @scenario specs/behaviours/editor-environments.feature: The e key opens an environment picker when no name is given
  it("opens a picker that lists dev and prod when the e key is pressed", function()
    write_env_file(DEV_PROD)
    local keymap = require("kulala.config.keymaps").default_global_keymaps["Select environment"]
    assert.are.equal("e", keymap[1])
    assert.is_true(vim.tbl_contains(keymap.ft, "http"))

    answer_picker(nil)
    keymap[2]()

    table.sort(picker.items)
    assert.are.same({ "dev", "prod" }, picker.items)
  end)

  -- @scenario specs/behaviours/editor-environments.feature: A missing env file prompts before one is created
  it("asks Create http-client.env.json? with the choices Yes and No when no env file exists", function()
    local asked = {}
    swap(vim.fn, "confirm", function(message, choices)
      table.insert(asked, { message, choices })
      return 2
    end)
    answer_picker(nil)

    Kulala.set_selected_env()

    assert.are.same({ { "Create http-client.env.json?", "&Yes\n&No" } }, asked)
  end)

  -- @scenario specs/behaviours/editor-environments.feature: No environment loaded shows the error No environment found
  it("shows the error No environment found when the env file defines no environments", function()
    write_env_file {}
    answer_picker(nil)

    Kulala.set_selected_env()

    assert.is_true(message_shown("No environment found"))
  end)
end)
