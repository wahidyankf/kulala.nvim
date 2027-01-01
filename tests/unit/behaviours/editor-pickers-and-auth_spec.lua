-- Unit binding for editor-pickers-and-auth.feature.
-- Hermetic: the pickers are doubles (snacks is not installed here, so its picker is a recorder), the files are the
-- doubles' in-memory store, curl is the doubles' curl, and the buffers and windows are scratch ones.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Kulala = require("kulala")
local Parser = require("kulala.parser.document")
local Waits = require("unit.waits")
local replace = require("test_helper.replace").replace

local DOC_LINES = {
  "### login",
  "# @name login",
  "GET https://example.com/login",
  "",
  "### list",
  "# @name list",
  "GET https://example.com/list",
}

local ENV_PATH = "/ws/http/http-client.env.json"
local PRIVATE_PATH = "/ws/http/http-client.private.env.json"
local AUTH_API = {
  Type = "OAuth2",
  ["Grant Type"] = "Client Credentials",
  ["Client ID"] = "client-id",
  ["Client Secret"] = "client-secret",
  ["Token URL"] = "https://auth.example.com/token",
  ["Revoke URL"] = "https://auth.example.com/revoke",
}

local picks -- the options of each snacks picker that opened, in order
local edits -- the commands that opened a file for editing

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

-- Installs snacks.picker (a recorder) or makes it fail to load, as a missing plugin does. Telescope never loads.
local function set_pickers(snacks_installed)
  package.loaded["snacks.picker"] = snacks_installed and fake_snacks() or nil
  package.preload["snacks.picker"] = not snacks_installed
      and function()
        error("module 'snacks.picker' is not installed")
      end
    or nil
  package.loaded["telescope"] = nil
  replace(package.preload, "telescope", function()
    error("module 'telescope' is not installed")
  end)
end

-- Loads a UI module again, so that its picker check runs under the installed picker state of this test.
local function fresh(name)
  package.loaded[name] = nil
  return require(name)
end

local function last_pick()
  return picks[#picks]
end

local function open_doc(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. ".http") -- a .http name makes the whole buffer the document
  vim.api.nvim_set_current_buf(buf)
  DB.set_current_buffer(buf)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  return buf
end

-- True once the predicate holds, checked for up to five seconds while the editor processes its events.
local function wait_until(predicate)
  return Waits.holds(function()
    return predicate() == true
  end)
end

local function json_file(path)
  return vim.json.decode(D.files[path])
end

-- The saved configuration "api" in a file's dev environment, or nil.
local function api_config(path)
  return vim.tbl_get(json_file(path), "dev", "Security", "Auth", "api")
end

-- The auth data that the private file holds for "api" (empty when none is saved).
local function saved_auth(path)
  return vim.tbl_get(json_file(path), "dev", "Security", "Auth", "api", "auth_data") or {}
end

local reverts = {} -- stubs of this test, put back in after_each

local function sent_urls()
  return vim.tbl_map(function(cmd)
    return cmd[#cmd]
  end, D.sent)
end

local function has_message(text)
  return vim.iter(D.messages):any(function(m)
    return m == text
  end)
end

describe("Request, environment and auth pickers (unit)", function()
  before_each(function()
    D.install()
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
    picks, edits = {}, {}
    vim.g.kulala_selected_env = "dev"
    D.files[ENV_PATH] = vim.json.encode { dev = { Security = { Auth = { api = AUTH_API } } } }
    D.files[PRIVATE_PATH] = vim.json.encode { dev = {} }
  end)

  after_each(function()
    pcall(Kulala.close)
    for i = #reverts, 1, -1 do
      reverts[i]:revert()
    end
    reverts = {}
    package.loaded["snacks.picker"] = nil
    package.preload["snacks.picker"] = nil
    package.loaded["telescope"] = nil
    package.preload["telescope"] = nil
    package.loaded["kulala.ui.request_manager"] = nil
    package.loaded["kulala.ui.env_manager"] = nil
    package.loaded["kulala.ui.auth_manager"] = nil
    package.loaded["kulala.cmd.oauth"] = nil
    D.reset()
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Sign-in opens the authorize page in a window and the redirect page tells the user to close the browser
  it("serves a redirect page that tells the user to close the browser after the code arrives", function()
    local handler
    stub(require("kulala.cmd.tcp"), "server", function(_, _, on_request)
      handler = on_request
      return { stop = function() end }
    end)
    D.files[ENV_PATH] = vim.json.encode {
      dev = {
        Security = {
          Auth = {
            api = {
              Type = "OAuth2",
              ["Grant Type"] = "Authorization Code",
              ["Client ID"] = "client-id",
              ["Redirect URL"] = "http://localhost:1234/cb",
              ["Auth URL"] = "https://auth.example.com/authorize",
              ["Token URL"] = "https://auth.example.com/token",
            },
          },
        },
      },
    }

    require("kulala.cmd.oauth").receive_code("api")
    local page = handler("code=abc123")
    -- The code is stored by a callback on the event loop; the wait keeps it inside this test's doubles.
    assert.is_true(vim.wait(1000, function()
      return (D.files[PRIVATE_PATH] or ""):find("abc123", 1, true) ~= nil
    end, 5))

    assert.is_truthy(page:find("You can close the browser now.", 1, true), page)
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: The f key picker jumps to the request the user picks
  it("moves the cursor to the line where the picked request starts", function()
    set_pickers(true)
    open_doc(DOC_LINES)

    Kulala.search()
    local closed = false
    last_pick().confirm({
      close = function()
        closed = true
      end,
    }, { text = "list", label = "list" })

    assert.is_true(closed)
    -- Line 5 is the ### separator; the list block starts on line 6, with its "# @name list" line.
    assert.is_same(6, vim.api.nvim_win_get_cursor(0)[1])
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: pickers.snacks.layout sets the layout of the environment picker
  it("opens the environment picker with the configured snacks layout", function()
    set_pickers(true)
    CONFIG.options.ui.pickers.snacks.layout = "ivy"
    open_doc { "GET https://example.com/login" }

    fresh("kulala.ui.env_manager").open()

    assert.is_same("ivy", last_pick().layout)
  end)

  local PICKER_CASES = {
    { key = "r", urls = { "https://example.com/list" } },
    { key = "a", urls = { "https://example.com/login", "https://example.com/list" } },
  }

  for _, case in ipairs(PICKER_CASES) do
    -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Request picker keys run the picked request or every request
    it("runs for the key " .. case.key .. " the requests that the scenario names", function()
      set_pickers(true)
      open_doc(DOC_LINES)
      fresh("kulala.ui.request_manager").open()

      last_pick().actions[case.key]({ close = function() end }, { text = "list", label = "list" })

      wait_until(function()
        return #D.sent >= #case.urls
      end)
      assert.is_same(case.urls, sent_urls())
    end)
  end

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Request picker warns when the buffer has no readable requests
  it("warns that no requests were found and opens no picker", function()
    set_pickers(true)
    open_doc { "this buffer holds no request" }
    -- The parser returns nil for a document with no valid requests (its documented result).
    reverts[#reverts + 1] = stub(Parser, "get_document", function()
      return nil
    end)

    fresh("kulala.ui.request_manager").open()

    assert.is_true(has_message("No requests found in the document"))
    assert.is_same(0, #picks)
  end)

  local AUTH_CASES = {
    { key = "a", outcome = "asked" },
    { key = "e", outcome = "edit" },
    { key = "p", outcome = "private" },
    { key = "m", outcome = "removed" },
    { key = "g", outcome = "acquired" },
    { key = "f", outcome = "refreshed" },
    { key = "r", outcome = "revoked" },
  }

  for _, case in ipairs(AUTH_CASES) do
    -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager keys act on the chosen auth configuration
    it("acts on the chosen auth configuration for the key " .. case.key, function()
      set_pickers(true)
      open_doc { "GET https://example.com/login" }
      D.answers["Enter new config name: "] = "new-api"
      local token = case.outcome == "refreshed" and "refreshed-token" or "new-token"
      D.replies["https://auth.example.com/token"] = { stats = '{"access_token":"' .. token .. '","expires_in":3600}' }
      D.replies["https://auth.example.com/revoke"] = { stats = "{}" }
      if case.outcome == "refreshed" then
        D.files[PRIVATE_PATH] = vim.json.encode {
          dev = {
            Security = {
              Auth = {
                api = {
                  auth_data = {
                    access_token = "old-token",
                    refresh_token = "refresh-1",
                    refresh_token_acquired_at = 1700000000,
                    refresh_token_expires_in = 3600,
                  },
                },
              },
            },
          },
        }
      end
      if case.outcome == "revoked" then
        D.files[PRIVATE_PATH] = vim.json.encode {
          dev = { Security = { Auth = { api = { auth_data = { access_token = "old-token" } } } } },
        }
      end
      -- The editor commands are recorded instead of run, so no file is opened.
      reverts[#reverts + 1] = stub(vim, "cmd", function(command)
        table.insert(edits, command)
      end)

      fresh("kulala.ui.auth_manager").open_auth_config()
      last_pick().actions[case.key]({ close = function() end }, { text = "api", label = "api" })

      if case.outcome == "asked" then
        assert.is_true(vim.iter(D.events):any(function(e)
          return e == "ask: Enter new config name: "
        end))
      elseif case.outcome == "edit" then
        ---@param c string
        assert.is_true(vim.iter(edits):any(function(c)
          return c:find("edit", 1, true) ~= nil and c:find(ENV_PATH, 1, true) ~= nil
        end))
      elseif case.outcome == "private" then
        ---@param c string
        assert.is_true(vim.iter(edits):any(function(c)
          return c:find("edit", 1, true) ~= nil and c:find(PRIVATE_PATH, 1, true) ~= nil
        end))
      elseif case.outcome == "removed" then
        assert.is_nil(api_config(ENV_PATH))
      elseif case.outcome == "acquired" then
        assert.is_true(wait_until(function()
          return saved_auth(PRIVATE_PATH).access_token == "new-token"
        end))
        assert.is_same("https://auth.example.com/token", sent_urls()[1])
      elseif case.outcome == "refreshed" then
        assert.is_true(wait_until(function()
          return saved_auth(PRIVATE_PATH).access_token == "refreshed-token"
        end))
        assert.is_true(vim.iter(D.sent):any(function(cmd)
          return table.concat(cmd, " "):find("grant_type=refresh_token", 1, true) ~= nil
        end))
      elseif case.outcome == "revoked" then
        assert.is_true(wait_until(function()
          return #D.sent >= 1
        end))
        assert.is_same("https://auth.example.com/revoke", sent_urls()[1])
        assert.is_nil(saved_auth(PRIVATE_PATH).access_token)
      end
    end)
  end

  local INFO_CASES = {
    { action = "a", message = "Added new Auth config: new-api" },
    { action = "m", message = "Removed Auth config: api" },
  }

  for _, case in ipairs(INFO_CASES) do
    -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Adding or removing an auth configuration shows an info message
    it("shows the info message for the action " .. case.action, function()
      set_pickers(true)
      open_doc { "GET https://example.com/login" }
      D.answers["Enter new config name: "] = "new-api"
      -- The user answers Yes to the removal question.
      reverts[#reverts + 1] = stub(vim.fn, "confirm", function()
        return 1
      end)

      fresh("kulala.ui.auth_manager").open_auth_config()
      last_pick().actions[case.action]({ close = function() end }, { text = "api", label = "api" })

      assert.is_true(has_message(case.message))
    end)
  end

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager warns when neither Telescope nor Snacks is installed
  it("warns that Telescope or Snacks is required and opens no picker", function()
    set_pickers(false)
    open_doc { "GET https://example.com/login" }

    fresh("kulala.ui.auth_manager").open_auth_config()

    assert.is_true(has_message("Telescope or Snacks is required for auth token management"))
    assert.is_same(0, #picks)
  end)
end)
