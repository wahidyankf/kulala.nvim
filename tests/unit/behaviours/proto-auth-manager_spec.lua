-- Unit binding for proto-auth-manager.feature.
-- Hermetic: the Authentication Manager is a recorder for snacks.picker (snacks is not installed here), the files are the
-- doubles' in-memory store, curl is the doubles' curl, and the buffers are scratch ones. Editor commands are recorded
-- instead of run, so no file is opened.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Keymaps = require("kulala.config.keymaps")
local Kulala = require("kulala")
local Waits = require("unit.waits")
local replace = require("test_helper.replace").replace

local AUTH_NAME = "auth-id"
local ENV_PATH = "/ws/http/http-client.env.json"
local PRIVATE_PATH = "/ws/http/http-client.private.env.json"
local AUTH_CONFIG = {
  Type = "OAuth2",
  ["Grant Type"] = "Client Credentials",
  ["Client ID"] = "client-id",
  ["Client Secret"] = "client-secret",
  ["Token URL"] = "https://auth.example.com/token",
  ["Revoke URL"] = "https://auth.example.com/revoke",
}

local picks, edits, reverts = {}, {}, {}

-- A recorder for snacks.picker: calling it records the options, as the real picker would show the picker.
local function fake_snacks()
  local picker = setmetatable({
    config = {
      layout = function()
        return {}
      end,
      get = function()
        return { ui_select = true }
      end,
    },
  }, {
    __call = function(_, opts)
      table.insert(picks, opts)
    end,
  })
  return picker
end

-- snacks.picker loads as the recorder, and telescope fails to load, as on a machine with only snacks.
local function set_pickers()
  package.loaded["snacks.picker"] = fake_snacks()
  package.loaded["telescope"] = nil
  replace(package.preload, "telescope", function()
    error("module 'telescope' is not installed")
  end)
end

-- Loads a UI module again, so that its picker check runs under the pickers of this test.
local function fresh(name)
  package.loaded[name] = nil
  return require(name)
end

local function last_pick()
  return picks[#picks]
end

local function open_doc(lines, filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. ".http")
  vim.api.nvim_set_current_buf(buf)
  DB.set_current_buffer(buf)
  if filetype then vim.bo[buf].filetype = filetype end
  return buf
end

local function json_file(path)
  return vim.json.decode(D.files[path])
end

local function api_config(path, name)
  return vim.tbl_get(json_file(path), "dev", "Security", "Auth", name or AUTH_NAME)
end

local function saved_auth(path)
  return vim.tbl_get(json_file(path), "dev", "Security", "Auth", AUTH_NAME, "auth_data") or {}
end

-- True once the predicate holds, checked for up to five seconds while the editor processes its events.
local function wait_until(predicate)
  return Waits.holds(function()
    return predicate() == true
  end)
end

local function sent_urls()
  return vim.tbl_map(function(cmd)
    return cmd[#cmd]
  end, D.sent)
end

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

-- Opens the Authentication Manager and presses a key on the configuration "auth-id", as the user does in the picker.
local function press(key)
  fresh("kulala.ui.auth_manager").open_auth_config()
  last_pick().actions[key]({ close = function() end }, { text = AUTH_NAME, label = AUTH_NAME })
end

describe("Authentication Manager keys (unit)", function()
  before_each(function()
    D.install()
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
    picks, edits = {}, {}
    vim.g.kulala_selected_env = "dev"
    D.files[ENV_PATH] = vim.json.encode { dev = { Security = { Auth = { [AUTH_NAME] = AUTH_CONFIG } } } }
    D.files[PRIVATE_PATH] = vim.json.encode { dev = {} }
    set_pickers()
  end)

  after_each(function()
    pcall(Kulala.close)
    for i = #reverts, 1, -1 do
      reverts[i]:revert()
    end
    reverts = {}
    package.loaded["snacks.picker"] = nil
    package.preload["telescope"] = nil
    package.loaded["telescope"] = nil
    package.loaded["kulala.ui.auth_manager"] = nil
    -- The OAuth module keeps its running coroutine in a module variable: a fresh module keeps one test's flow out of the next.
    package.loaded["kulala.cmd.oauth"] = nil
    D.reset()
  end)

  -- Presses the keys of the Ru chord (the leader key, then R and u) in a buffer of the given file type.
  local FILETYPE_CASES = { "http", "rest" }

  for _, filetype in ipairs(FILETYPE_CASES) do
    -- @scenario specs/behaviours/proto-auth-manager.feature: The Ru keymap opens the Authentication Manager in http and rest files
    it("opens the Authentication Manager when the Ru keys are pressed in a " .. filetype .. " buffer", function()
      -- The Ru chord exists only when global keymaps are on, which the docs make the opt-in (default off).
      CONFIG.options.global_keymaps = true
      Keymaps.setup_global_keymaps()
      open_doc({ "GET https://example.com/login" }, filetype)
      fresh("kulala.ui.auth_manager")

      vim.api.nvim_feedkeys(vim.keycode("<leader>Ru"), "mx", false)

      assert.is_same("Auth Configurations", last_pick().title)
    end)
  end

  local EDIT_CASES = {
    { key = "e", file = ENV_PATH },
    { key = "p", file = PRIVATE_PATH },
  }

  for _, case in ipairs(EDIT_CASES) do
    -- @scenario specs/behaviours/proto-auth-manager.feature: The a, e, p and m keys add, edit, edit privately and remove a configuration
    it("opens " .. case.file .. " for editing with the key " .. case.key, function()
      open_doc { "GET https://example.com/login" }
      reverts[#reverts + 1] = stub(vim, "cmd", function(command)
        table.insert(edits, command)
      end)

      press(case.key)

      ---@param command string
      assert.is_true(vim.iter(edits):any(function(command)
        return command:find("edit", 1, true) ~= nil and command:find(case.file, 1, true) ~= nil
      end))
    end)
  end

  -- @scenario specs/behaviours/proto-auth-manager.feature: The a, e, p and m keys add, edit, edit privately and remove a configuration
  it("adds a configuration template to http-client.env.json with the key a", function()
    open_doc { "GET https://example.com/login" }
    D.answers["Enter new config name: "] = "new-config"

    press("a")

    assert.is_same("OAuth2", api_config(ENV_PATH, "new-config").Type)
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The a, e, p and m keys add, edit, edit privately and remove a configuration
  it("removes the configuration auth-id with the key m when the user confirms", function()
    open_doc { "GET https://example.com/login" }
    reverts[#reverts + 1] = stub(vim.fn, "confirm", function()
      return 1
    end)

    press("m")

    assert.is_nil(api_config(ENV_PATH))
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The g, f and r keys acquire, refresh and revoke an access token
  it("acquires a new access token for auth-id with the key g", function()
    open_doc { "GET https://example.com/login" }
    D.replies["https://auth.example.com/token"] = { stats = '{"access_token":"new-token","expires_in":3600}' }

    press("g")

    assert.is_true(wait_until(function()
      return saved_auth(PRIVATE_PATH).access_token == "new-token"
    end))
    assert.is_same("https://auth.example.com/token", sent_urls()[1])
    assert.is_same("grant_type=client_credentials", arg_after(D.sent[1], "-d"))
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The g, f and r keys acquire, refresh and revoke an access token
  it("refreshes the access token for auth-id with the key f", function()
    open_doc { "GET https://example.com/login" }
    D.files[PRIVATE_PATH] = vim.json.encode {
      dev = {
        Security = {
          Auth = {
            [AUTH_NAME] = {
              auth_data = {
                access_token = "saved-token",
                refresh_token = "refresh-1",
                refresh_token_acquired_at = 1700000000,
                refresh_token_expires_in = 3600,
              },
            },
          },
        },
      },
    }
    D.replies["https://auth.example.com/token"] = { stats = '{"access_token":"refreshed-token","expires_in":3600}' }

    press("f")

    assert.is_true(wait_until(function()
      return saved_auth(PRIVATE_PATH).access_token == "refreshed-token"
    end))
    assert.is_true(arg_after(D.sent[1], "-d"):find("grant_type=refresh_token", 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The g, f and r keys acquire, refresh and revoke an access token
  it("revokes the access token for auth-id with the key r and removes its data", function()
    open_doc { "GET https://example.com/login" }
    D.files[PRIVATE_PATH] = vim.json.encode {
      dev = { Security = { Auth = { [AUTH_NAME] = { auth_data = { access_token = "saved-token" } } } } },
    }
    D.replies["https://auth.example.com/revoke"] = { stats = "{}" }

    press("r")

    assert.is_true(wait_until(function()
      return #D.sent >= 1
    end))
    assert.is_same("https://auth.example.com/revoke", sent_urls()[1])
    assert.is_nil(saved_auth(PRIVATE_PATH).access_token)
  end)
end)
