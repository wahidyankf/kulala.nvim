-- Unit binding for editor-keymaps.feature.
-- Behaviour unit specs. Hermetic: every boundary is a double for one test (see tests/unit/README.md).
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local KEYMAPS = require("kulala.config.keymaps")
local Kulala = require("kulala")
local UI = require("kulala.ui")
-- The plugin modules load here, before the hermetic helper is installed for a test.

local real_cmd = vim.cmd

-- `:edit` of a path that the doubles hold opens it from the in-memory file system, without the file events that a
-- real new file would fire. Every other command runs as it does.
local function cmd_double(command)
  local path = command:match("^edit (.+)$")
  if not path or D.files[path] == nil then return real_cmd(command) end
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  real_cmd("noautocmd file " .. path)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(D.files[path], "\n", { plain = true }))
  D.bufs[#D.bufs + 1] = buf
end

-- A key press runs through the real keymaps: "x" executes the typed keys before the call returns.
local function press(keys)
  vim.api.nvim_feedkeys(keys, "mx", false)
end

-- The global keymap names of the defaults and the names the tests add; only these keymaps are removed afterwards.
local KEYMAP_NAMES = vim.list_extend(vim.tbl_keys(KEYMAPS.default_global_keymaps), { "Second send key" })

local function drop_global_keymaps()
  for _, mode in ipairs { "n", "v" } do
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      if map.desc and vim.tbl_contains(KEYMAP_NAMES, map.desc) then pcall(vim.api.nvim_del_keymap, mode, map.lhs) end
    end
  end
end

-- Sets the options, then creates the global keymaps for them, as the setup of the plugin does.
local function set_keymaps(opts)
  CONFIG.set(opts)
  KEYMAPS.setup_global_keymaps()
end

local function mapped(lhs, mode)
  return vim.fn.maparg(lhs, mode or "n") ~= ""
end

local function open_http(lines, ft)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. "." .. (ft or "http"))
  vim.api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = ft or "http"
  DB.set_current_buffer(buf)
  return buf
end

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function buffer_has_key(buf, lhs)
  ---@param map vim.api.keyset.get_keymap
  return vim.iter(vim.api.nvim_buf_get_keymap(buf, "n")):any(function(map)
    return map.lhs == lhs
  end)
end

local function floating_windows()
  return vim
    .iter(vim.api.nvim_list_wins())
    ---@param win integer
    :filter(function(win)
      return vim.api.nvim_win_get_config(win).relative ~= ""
    end)
    :totable()
end

-- Two requests and a third one, separated by ###, for the jump keys.
local THREE_REQUESTS = {
  "GET https://example.test/one",
  "###",
  "GET https://example.test/two",
  "###",
  "GET https://example.test/three",
}

-- A response for every request of a test: the headers and body that the curl double writes back.
local function reply_with_headers()
  D.replies["*"] = {
    headers = "HTTP/1.1 200 OK\nX-Kx: yes\nContent-Type: text/plain\n\n",
    body = "hello",
    code = 0,
    stats = '{ "response_code": 200 }',
  }
end

-- Closes the floating windows that earlier tests left, so that the next split starts from a normal window.
local function close_floating_windows()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then vim.api.nvim_win_close(win, true) end
  end
end

-- Runs a request document with the result window open, and returns once its response has arrived.
local function open_result_window(lines)
  local buf = open_http(lines)
  Kulala.run_all()
  vim.wait(3000, function()
    return #DB.global_data.responses >= 1
  end, 5)
  local kulala_buf = UI.get_kulala_buffer()
  assert.is_not_nil(kulala_buf, "the result window should be open")
  return buf, kulala_buf
end

local function focus_window_of(buf)
  vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
end

describe("editor keymaps", function()
  local saved_jar

  before_each(function()
    D.install()
    close_floating_windows()
    rawset(vim, "cmd", cmd_double)
    CONFIG.set { debug = 3 }
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
    stub(vim.fn, "strftime", function()
      return "2023-11-14 22:13:20" -- the report summary's time, fixed for the test
    end)
    reply_with_headers()
    saved_jar = GLOBALS.COOKIES_JAR_FILE
  end)

  after_each(function()
    drop_global_keymaps()
    CONFIG.set { global_keymaps = false }
    KEYMAPS.setup_global_keymaps()
    vim.api.nvim_create_augroup("Kulala filetype setup for *.rest", { clear = true })
    GLOBALS.COOKIES_JAR_FILE = saved_jar
    rawset(vim, "cmd", real_cmd)
    close_floating_windows()
    real_cmd("silent! only")
    local kulala_buf = UI.get_kulala_buffer()
    if kulala_buf and vim.api.nvim_buf_is_valid(kulala_buf) then
      vim.api.nvim_buf_delete(kulala_buf, { force = true })
    end
    D.reset()
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: lsp.keymaps decides whether the K hover key is mapped
  it("maps K in an http buffer only when lsp.keymaps is true", function()
    local cases = { { setting = false, mapped = false }, { setting = true, mapped = true } }
    for _, case in ipairs(cases) do
      drop_global_keymaps()
      pcall(vim.api.nvim_del_augroup_by_name, "Kulala filetype setup for *.http")
      set_keymaps { lsp = { keymaps = case.setting } }

      local buf = open_http { "GET https://example.test/status" }

      ---@param map vim.api.keyset.get_keymap
      local k = vim.iter(vim.api.nvim_buf_get_keymap(buf, "n")):find(function(map)
        return map.lhs == "K"
      end)
      -- Kulala's own K is described as "Hover"; the default row leaves K to Neovim's LSP defaults
      assert.equal(case.mapped, k ~= nil and k.desc == "Hover", "lsp.keymaps=" .. tostring(case.setting))
    end
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: The n and p keys jump between requests in an http buffer
  it("moves the cursor from request two to request three when n is pressed", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    local buf = open_http(THREE_REQUESTS)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })

    press("n")

    assert.are.equal(buf, vim.api.nvim_get_current_buf())
    assert.are.equal(5, vim.api.nvim_win_get_cursor(0)[1])
    assert.is_true(lines_of(buf)[5]:find("/three", 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: The n and p keys jump between requests in an http buffer
  it("moves the cursor from request two to request one when p is pressed", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    open_http(THREE_REQUESTS)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })

    press("p")

    assert.are.equal(1, vim.api.nvim_win_get_cursor(0)[1])
    assert.is_true(lines_of(0)[1]:find("/one", 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: The j key opens the cookies jar for editing
  it("opens the cookies jar file in a buffer for editing when j is pressed", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    local jar = "/unit/cookies.txt"
    GLOBALS.COOKIES_JAR_FILE = jar
    D.files[jar] = "# Netscape HTTP Cookie File"
    open_http { "GET https://example.test/status" }

    press("j")

    assert.are.equal(jar, vim.api.nvim_buf_get_name(0))
    assert.are.same({ "# Netscape HTTP Cookie File" }, lines_of(0))
    assert.is_true(vim.bo.modifiable)
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Global keys are mapped only when global_keymaps is on
  it("leaves the global send key unmapped while global_keymaps is at its default", function()
    set_keymaps {}

    assert.is_false(mapped("<leader>Rs"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Global keys are mapped only when global_keymaps is on
  it("maps the global send key under the leader R prefix when global_keymaps is true", function()
    set_keymaps { global_keymaps = true }

    assert.is_true(mapped("<leader>Rs"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Global keys sit under leader R unless global_keymaps_prefix changes it
  it("maps the global send key under leader R when the prefix is left at its default", function()
    set_keymaps { global_keymaps = true }

    assert.is_true(mapped("<leader>Rs"))
    assert.is_false(mapped("kxs"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Global keys sit under leader R unless global_keymaps_prefix changes it
  it("maps the global send key under the prefix kx and not under leader R when the prefix is kx", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "kx" }

    assert.is_true(mapped("kxs"))
    assert.is_false(mapped("<leader>Rs"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Keys with a filetype work only in http and rest buffers
  it("opens the parsed request in a floating window when i is pressed in an http buffer", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    open_http { "GET https://example.test/status" }
    local before = #floating_windows()

    press("i")

    assert.is_true(#floating_windows() > before)
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Keys with a filetype work only in http and rest buffers
  it("opens the parsed request in a floating window when i is pressed in a rest buffer", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    open_http({ "GET https://example.test/status" }, "rest")
    local before = #floating_windows()

    press("i")

    assert.is_true(#floating_windows() > before)
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Keys with a filetype work only in http and rest buffers
  it("opens no floating window when i is pressed in a json buffer", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    local buf = open_http({ "GET https://example.test/status" }, "json")
    local before = #floating_windows()

    assert.is_false(buffer_has_key(buf, "i"))
    press("i")

    assert.are.equal(before, #floating_windows())
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Custom global keys add to, replace or disable the default keys
  it("keeps the default send key mapped and maps the custom key when a second key is added", function()
    set_keymaps {
      global_keymaps = { ["Second send key"] = { "kz", function() end, mode = { "n", "v" } } },
    }

    assert.is_true(mapped("<leader>Rs"))
    assert.is_true(mapped("kz"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Custom global keys add to, replace or disable the default keys
  it("unmaps the default send key and maps the custom key when the default send key is replaced", function()
    set_keymaps {
      global_keymaps = { ["Send request"] = { "kz", function() end, mode = { "n", "v" } } },
    }

    assert.is_false(mapped("<leader>Rs"))
    assert.is_true(mapped("kz"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Custom global keys add to, replace or disable the default keys
  it("unmaps both the default send key and the custom key when the default send key is disabled", function()
    set_keymaps { global_keymaps = { ["Send request"] = false } }

    assert.is_false(mapped("<leader>Rs"))
    assert.is_false(mapped("kz"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Result window keys do nothing in an http buffer
  it("leaves the result window pane unchanged when H is pressed in the http buffer", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    local http_buf, kulala_buf = open_result_window { "GET https://example.test/status" }
    local lines_before = lines_of(kulala_buf)
    focus_window_of(http_buf)

    press("H")

    assert.are.equal("body", CONFIG.get().default_view)
    assert.are.same(lines_before, lines_of(kulala_buf))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Turning off kulala_keymaps removes the result window keys
  it("leaves the result window pane unchanged when H is pressed there with kulala_keymaps off", function()
    CONFIG.set { kulala_keymaps = false }
    local _, kulala_buf = open_result_window { "GET https://example.test/status" }
    local lines_before = lines_of(kulala_buf)
    focus_window_of(kulala_buf)

    press("H")

    assert.are.equal("body", CONFIG.get().default_view)
    assert.are.same(lines_before, lines_of(kulala_buf))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: kulala_keymaps_prefix puts a prefix before the result window keys
  it("shows the headers pane when kx and then H are pressed in the result window", function()
    CONFIG.set { kulala_keymaps_prefix = "kx" }
    local _, kulala_buf = open_result_window { "GET https://example.test/status" }
    focus_window_of(kulala_buf)

    press("kxH")

    assert.are.equal("headers", CONFIG.get().default_view)
    ---@param line string
    assert.is_true(vim.iter(lines_of(kulala_buf)):any(function(line)
      return line:find("X-Kx: yes", 1, true) ~= nil
    end))
  end)
end)
