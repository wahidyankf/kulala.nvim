-- Integration binding for editor-pickers-and-auth.feature.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Kulala = require("kulala")

local Oauth = require("kulala.cmd.oauth")
local h = require("test_helper")
local replace = require("test_helper.replace").replace

-- A free loopback port, and a browser request to the redirect listener on it (the bytes after the header block).
local function free_port()
  local probe = assert(vim.uv.new_tcp())
  assert(probe:bind("127.0.0.1", 0))
  local port = probe:getsockname().port
  probe:close()
  vim.wait(50)
  return port
end

local function browser_get(port, target)
  local client, chunks, done = assert(vim.uv.new_tcp()), {}, false
  client:connect("127.0.0.1", port, function(err)
    assert(not err, err)
    client:write("GET " .. target .. " HTTP/1.1\r\nHost: localhost\r\n\r\n")
    client:read_start(function(_, chunk)
      if chunk then
        table.insert(chunks, chunk)
      else
        done = true
        client:close()
      end
    end)
  end)
  vim.wait(3000, function()
    return done
  end, 5)
  local response = table.concat(chunks)
  return response:match("\r\n\r\n(.*)$") or response
end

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

describe("Request, environment and auth pickers (integration)", function()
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
  local function use_no_picker()
    package.loaded["snacks.picker"] = nil
    replace(package.preload, "snacks.picker", function()
      error("module 'snacks.picker' is not installed")
    end)
    package.loaded["telescope"] = nil
    replace(package.preload, "telescope", function()
      error("module 'telescope' is not installed")
    end)
  end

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

  local REQUESTS = {
    "### login",
    "# @name login",
    "GET https://example.com/login",
    "",
    "### list",
    "# @name list",
    "GET https://example.com/list",
  }

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Sign-in opens the authorize page in a window and the redirect page tells the user to close the browser
  it("Sign-in opens the authorize page and the redirect page tells the user to close the browser", function()
    local port = free_port()
    write_file("http-client.env.json", {
      vim.json.encode {
        dev = {
          Security = {
            Auth = {
              api = {
                Type = "OAuth2",
                ["Grant Type"] = "Authorization Code",
                ["Client ID"] = "client-id",
                ["Redirect URL"] = "http://localhost:" .. port .. "/cb",
                ["Auth URL"] = "https://auth.example.com/authorize",
                ["Token URL"] = "https://auth.example.com/token",
              },
            },
          },
        },
      },
    })
    write_file("http-client.private.env.json", { vim.json.encode { dev = {} } })
    DB.set_current_buffer(open_file(write_file("main.http", { "GET https://example.com/login" })))
    vim.g.kulala_selected_env = "dev"
    local opened = {}
    local real_system = vim.system
    local open_stub = stub(vim.ui, "open", function(url)
      table.insert(opened, url)
      return true
    end)
    local system_stub = stub(vim, "system", function(cmd, opts, on_exit)
      if cmd[1] ~= "curl" then return real_system(cmd, opts, on_exit) end
      if on_exit then
        on_exit { code = 0, signal = 0, stdout = '{"access_token":"tok-1","expires_in":3600}', stderr = "" }
      end
      return {
        wait = function()
          return {}
        end,
        kill = function() end,
      }
    end)

    local ok, err = pcall(function()
      Oauth.acquire_token_manually("api")
      vim.wait(3000, function()
        return #opened > 0
      end, 5)
      vim.wait(3000, function()
        return vim.iter(output.log):any(function(line)
          return tostring(line):find("127.0.0.1:" .. port, 1, true) ~= nil
        end)
      end, 5)

      assert.is_truthy(
        opened[1] and opened[1]:find("https://auth.example.com/authorize", 1, true),
        vim.inspect(output.log)
      )
      assert.is_true(browser_get(port, "/cb?code=abc123"):find("close the browser", 1, true) ~= nil)
    end)

    open_stub:revert()
    system_stub:revert()
    assert(ok, err)
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: The f key picker jumps to the request the user picks
  it("moves the cursor of the real window to the request that the user picks", function()
    use_no_picker()
    write_file("requests.http", REQUESTS)
    open_file(dir .. "/requests.http")
    reverts[#reverts + 1] = stub(vim.ui, "select", function(items, _, on_choice)
      assert.is_same({ "login", "list" }, items)
      on_choice("list")
    end)

    Kulala.search()

    assert.is_same(6, vim.api.nvim_win_get_cursor(0)[1])
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: pickers.snacks.layout sets the layout of the environment picker
  it("opens the environment picker of a real environment file with the configured layout", function()
    use_snacks()
    CONFIG.options.ui.pickers.snacks.layout = "ivy"
    write_file("http-client.env.json", { '{ "dev": { "host": "example.com" } }' })
    write_file("requests.http", { "GET https://example.com/login" })
    open_file(dir .. "/requests.http")
    vim.g.kulala_selected_env = "dev"

    require("kulala.ui.env_manager").open()

    assert.is_same("ivy", last_pick().layout)
  end)

  local PICKER_CASES = {
    { key = "r", urls = { "https://example.com/list" } },
    { key = "a", urls = { "https://example.com/login", "https://example.com/list" } },
  }

  for _, case in ipairs(PICKER_CASES) do
    -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Request picker keys run the picked request or every request
    it("runs the requests of a real file for the key " .. case.key, function()
      use_snacks()
      write_file("requests.http", REQUESTS)
      open_file(dir .. "/requests.http")
      require("kulala.ui.request_manager").open()

      last_pick().actions[case.key]({ close = function() end }, { text = "list", label = "list" })

      wait_for(function()
        return #sent >= #case.urls
      end)
      assert.is_same(case.urls, sent_urls())
    end)
  end

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Request picker warns when the buffer has no readable requests
  it("warns that no requests were found in an empty real file and opens no picker", function()
    use_snacks()
    write_file("empty.http", {})
    open_file(dir .. "/empty.http")

    require("kulala.ui.request_manager").open()

    assert.is_true(vim.iter(output.log):any(function(line)
      return line == "No requests found in the document"
    end))
    assert.is_same(0, #picks)
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Adding or removing an auth configuration shows an info message
  it("shows the info message when a configuration is added to the real environment file", function()
    use_snacks()
    write_file("http-client.env.json", { '{ "dev": { "Security": { "Auth": { "api": {} } } } }' })
    write_file("requests.http", { "GET https://example.com/login" })
    open_file(dir .. "/requests.http")
    vim.g.kulala_selected_env = "dev"
    h.Input.stub { ["Enter new config name: "] = "new-api" }

    require("kulala.ui.auth_manager").open_auth_config()
    last_pick().actions.a({ close = function() end }, { text = "api", label = "api" })
    h.Input.reset()

    assert.is_true(vim.iter(output.log):any(function(line)
      return line == "Added new Auth config: new-api"
    end))
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager warns when neither Telescope nor Snacks is installed
  it("warns that Telescope or Snacks is required when neither picker is installed", function()
    use_no_picker()
    write_file("requests.http", { "GET https://example.com/login" })
    open_file(dir .. "/requests.http")

    require("kulala.ui.auth_manager").open_auth_config()

    assert.is_true(vim.iter(output.log):any(function(line)
      return line == "Telescope or Snacks is required for auth token management"
    end))
  end)
  -- Writes the environment files of an "api" configuration, with its private auth data, for the auth manager keys.
  local function write_auth_files(private_auth_data)
    write_file("http-client.env.json", {
      '{ "dev": { "Security": { "Auth": { "api": {',
      '"Type": "OAuth2", "Grant Type": "Client Credentials", "Client ID": "client-id",'
        .. ' "Client Secret": "client-secret",',
      '"Token URL": "https://auth.example.com/token", "Revoke URL": "https://auth.example.com/revoke" } } } } }',
    })
    write_file(
      "http-client.private.env.json",
      { vim.json.encode { dev = { Security = { Auth = { api = { auth_data = private_auth_data or {} } } } } } }
    )
    write_file("requests.http", { "GET https://example.com/login" })
    open_file(dir .. "/requests.http")
    vim.g.kulala_selected_env = "dev"
  end

  local function read_json(name)
    return vim.json.decode(table.concat(vim.fn.readfile(dir .. "/" .. name), "\n"))
  end

  local function press_auth(key)
    require("kulala.ui.auth_manager").open_auth_config()
    last_pick().actions[key]({ close = function() end }, { text = "api", label = "api" })
  end

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager keys act on the chosen auth configuration
  it("asks for the name of a new auth configuration with the key a", function()
    use_snacks()
    write_auth_files()
    h.Input.stub { ["Enter new config name: "] = "new-api" }

    press_auth("a")
    h.Input.reset()

    assert.is_not_nil(read_json("http-client.env.json").dev.Security.Auth["new-api"])
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager keys act on the chosen auth configuration
  it("opens the environment file for editing with the key e", function()
    use_snacks()
    write_auth_files()

    press_auth("e")

    assert.is_true(vim.api.nvim_buf_get_name(0):find("http-client.env.json", 1, true) ~= nil)
    assert.is_true(text_of(0):find('"api"', 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager keys act on the chosen auth configuration
  it("opens the private environment file for editing with the key p", function()
    use_snacks()
    write_auth_files()

    press_auth("p")

    assert.is_true(vim.api.nvim_buf_get_name(0):find("http-client.private.env.json", 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager keys act on the chosen auth configuration
  it("removes the api configuration with the key m when the user confirms", function()
    use_snacks()
    write_auth_files()
    reverts[#reverts + 1] = stub(vim.fn, "confirm", function()
      return 1
    end)

    press_auth("m")

    assert.is_nil(read_json("http-client.env.json").dev.Security.Auth.api)
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager keys act on the chosen auth configuration
  it("acquires a new token for api with the key g and saves it in the private file", function()
    use_snacks()
    write_auth_files()
    curl.stub { ["https://auth.example.com/token"] = { stats = '{"access_token":"new-token","expires_in":3600}' } }

    press_auth("g")

    assert.is_true(wait_for(function()
      return read_json("http-client.private.env.json").dev.Security.Auth.api.auth_data.access_token == "new-token"
    end))
    assert.is_same("https://auth.example.com/token", sent_urls()[1])
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager keys act on the chosen auth configuration
  it("refreshes the token for api with the key f and saves the new token", function()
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
      return read_json("http-client.private.env.json").dev.Security.Auth.api.auth_data.access_token == "refreshed-token"
    end))
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Auth manager keys act on the chosen auth configuration
  it("revokes the token for api with the key r and removes it from the private file", function()
    use_snacks()
    write_auth_files { access_token = "saved-token" }
    curl.stub { ["https://auth.example.com/revoke"] = { stats = "{}" } }

    press_auth("r")

    assert.is_true(wait_for(function()
      return #sent >= 1
    end))
    assert.is_same("https://auth.example.com/revoke", sent_urls()[1])
    assert.is_nil(read_json("http-client.private.env.json").dev.Security.Auth.api.auth_data.access_token)
  end)

  -- @scenario specs/behaviours/editor-pickers-and-auth.feature: Adding or removing an auth configuration shows an info message
  it("shows the info message when the configuration named api is removed", function()
    use_snacks()
    write_auth_files()
    reverts[#reverts + 1] = stub(vim.fn, "confirm", function()
      return 1
    end)

    press_auth("m")

    assert.is_true(vim.iter(output.log):any(function(line)
      return line == "Removed Auth config: api"
    end))
  end)
end)
