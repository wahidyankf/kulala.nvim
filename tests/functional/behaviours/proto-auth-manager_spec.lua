-- Integration binding for proto-auth-manager.feature.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")

local h = require("test_helper")
local replace = require("test_helper.replace").replace

-- Real files and real buffers: the .http and http-client.env.json files are written to a temp folder and opened, so the
-- requests, the environment and the cursor are the ones a user sees. curl is the stubbed one and never starts. The
-- snacks picker is not installed here, so its picker is a recorder of the options it opens with (a UI boundary).
-- EDITOR-93 is the exception: it runs with no picker module, as a machine without Telescope or Snacks does.

local PICKER_MODULES =
  { "kulala.ui.request_manager", "kulala.ui.env_manager", "kulala.ui.auth_manager", "kulala.cmd.oauth" }

local function text_of(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

local function reload_ui_modules()
  for _, name in ipairs(PICKER_MODULES) do
    package.loaded[name] = nil
  end
end

describe("Authentication Manager keys (integration)", function()
  local dir, picks, curl, system, output, saved_options, reverts, sent

  local function write_file(name, lines)
    local path = dir .. "/" .. name
    vim.fn.writefile(lines, path)
    return path
  end

  local function open_file(path)
    vim.cmd.edit(path)
    return vim.api.nvim_get_current_buf()
  end

  local function last_pick()
    return picks[#picks]
  end

  -- The snacks picker recorder: each opening of the picker is recorded with its options.
  local function use_snacks()
    package.preload["snacks.picker"] = nil
    package.loaded["snacks.picker"] = setmetatable({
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
    package.loaded["telescope"] = nil
    replace(package.preload, "telescope", function()
      error("module 'telescope' is not installed")
    end)
  end

  -- Neither Telescope nor Snacks loads, as on a machine with neither plugin.
  local function wait_for(predicate)
    return vim.wait(3000, predicate, 5)
  end

  local function sent_urls()
    return vim.tbl_map(function(cmd)
      return cmd[#cmd]
    end, sent)
  end

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    sent, picks, reverts = {}, {}, {}
    curl = h.Curl.stub { ["*"] = { stats = '{"response_code": 200}' } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        table.insert(sent, sys.args.cmd)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    CONFIG.setup {
      default_view = "body",
      display_mode = "split",
      debug = true,
      global_keymaps = false,
      global_keymaps_prefix = "",
    }
    DB.data = nil
    DB.global_data.responses = {}
    DB.global_data.replay = nil
    dir = vim.fn.tempname() .. "-editor-pickers"
    vim.fn.mkdir(dir, "p")
    reload_ui_modules()
  end)

  after_each(function()
    for i = #reverts, 1, -1 do
      reverts[i]:revert()
    end
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    package.loaded["snacks.picker"] = nil
    package.preload["snacks.picker"] = nil
    package.loaded["telescope"] = nil
    package.preload["telescope"] = nil
    reload_ui_modules()
    vim.g.kulala_selected_env = nil
    DB.data = nil
    vim.fn.delete(dir, "rf")
  end)

  -- Writes the environment files of the "auth-id" configuration, with its private auth data, and opens a request file.
  local function write_auth_files(private_auth_data)
    write_file("http-client.env.json", {
      '{ "dev": { "Security": { "Auth": { "auth-id": {',
      '"Type": "OAuth2", "Grant Type": "Client Credentials", "Client ID": "client-id",'
        .. ' "Client Secret": "client-secret",',
      '"Token URL": "https://auth.example.com/token", "Revoke URL": "https://auth.example.com/revoke" } } } } }',
    })
    write_file("http-client.private.env.json", {
      vim.json.encode { dev = { Security = { Auth = { ["auth-id"] = { auth_data = private_auth_data or {} } } } } },
    })
    write_file("requests.http", { "GET https://example.com/login" })
    open_file(dir .. "/requests.http")
    vim.g.kulala_selected_env = "dev"
  end

  local function read_json(name)
    return vim.json.decode(table.concat(vim.fn.readfile(dir .. "/" .. name), "\n"))
  end

  local function press_auth(key)
    require("kulala.ui.auth_manager").open_auth_config()
    last_pick().actions[key]({ close = function() end }, { text = "auth-id", label = "auth-id" })
  end

  local FILETYPE_CASES = { "http", "rest" }

  for _, filetype in ipairs(FILETYPE_CASES) do
    -- @scenario specs/behaviours/proto-auth-manager.feature: The Ru keymap opens the Authentication Manager in http and rest files
    it("opens the Authentication Manager with the Ru keys in a real " .. filetype .. " buffer", function()
      use_snacks()
      CONFIG.setup {
        default_view = "body",
        display_mode = "split",
        debug = true,
        global_keymaps = true,
        global_keymaps_prefix = "<leader>R",
      }
      write_file("requests." .. filetype, { "GET https://example.com/login" })
      write_file("http-client.env.json", { '{ "dev": { "Security": { "Auth": { "auth-id": {} } } } }' })
      open_file(dir .. "/requests." .. filetype)
      vim.bo.filetype = filetype
      vim.g.kulala_selected_env = "dev"

      vim.api.nvim_feedkeys(vim.keycode("<leader>Ru"), "mx", false)

      assert.is_same("Auth Configurations", last_pick().title)
    end)
  end

  -- @scenario specs/behaviours/proto-auth-manager.feature: The a, e, p and m keys add, edit, edit privately and remove a configuration
  it("adds a configuration template to the real http-client.env.json with the key a", function()
    use_snacks()
    write_auth_files()
    h.Input.stub { ["Enter new config name: "] = "new-config" }

    press_auth("a")
    h.Input.reset()

    assert.is_same("OAuth2", read_json("http-client.env.json").dev.Security.Auth["new-config"].Type)
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The a, e, p and m keys add, edit, edit privately and remove a configuration
  it("opens the real http-client.env.json for editing with the key e", function()
    use_snacks()
    write_auth_files()

    press_auth("e")

    assert.is_true(vim.api.nvim_buf_get_name(0):find("http-client.env.json", 1, true) ~= nil)
    assert.is_true(text_of(0):find('"auth-id"', 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The a, e, p and m keys add, edit, edit privately and remove a configuration
  it("opens the real http-client.private.env.json for editing with the key p", function()
    use_snacks()
    write_auth_files()

    press_auth("p")

    assert.is_true(vim.api.nvim_buf_get_name(0):find("http-client.private.env.json", 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The a, e, p and m keys add, edit, edit privately and remove a configuration
  it("removes the configuration auth-id from the real file with the key m when the user confirms", function()
    use_snacks()
    write_auth_files()
    reverts[#reverts + 1] = stub(vim.fn, "confirm", function()
      return 1
    end)

    press_auth("m")

    assert.is_nil(read_json("http-client.env.json").dev.Security.Auth["auth-id"])
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The g, f and r keys acquire, refresh and revoke an access token
  it("acquires a new access token for auth-id with the key g and saves it", function()
    use_snacks()
    write_auth_files()
    curl.stub { ["https://auth.example.com/token"] = { stats = '{"access_token":"new-token","expires_in":3600}' } }

    press_auth("g")

    assert.is_true(wait_for(function()
      return read_json("http-client.private.env.json").dev.Security.Auth["auth-id"].auth_data.access_token
        == "new-token"
    end))
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The g, f and r keys acquire, refresh and revoke an access token
  it("refreshes the access token for auth-id with the key f and saves the new one", function()
    use_snacks()
    write_auth_files {
      access_token = "saved-token",
      refresh_token = "refresh-1",
      refresh_token_acquired_at = os.time(),
      refresh_token_expires_in = 3600,
    }
    curl.stub {
      ["https://auth.example.com/token"] = { stats = '{"access_token":"refreshed-token","expires_in":3600}' },
    }

    press_auth("f")

    assert.is_true(wait_for(function()
      return read_json("http-client.private.env.json").dev.Security.Auth["auth-id"].auth_data.access_token
        == "refreshed-token"
    end))
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The g, f and r keys acquire, refresh and revoke an access token
  it("revokes the access token for auth-id with the key r and removes it from the private file", function()
    use_snacks()
    write_auth_files { access_token = "saved-token" }
    curl.stub { ["https://auth.example.com/revoke"] = { stats = "{}" } }

    press_auth("r")

    assert.is_true(wait_for(function()
      return #sent >= 1
    end))
    assert.is_same("https://auth.example.com/revoke", sent_urls()[1])
    assert.is_nil(read_json("http-client.private.env.json").dev.Security.Auth["auth-id"].auth_data.access_token)
  end)
end)
