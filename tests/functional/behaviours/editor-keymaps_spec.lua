-- Integration binding for editor-keymaps.feature.
-- The real keymaps, buffers, windows and files run on this machine. Only the curl process is replaced, so no request
-- leaves the machine.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local UI = require("kulala.ui")
local h = require("test_helper")
local replace = require("test_helper.replace").replace

vim.g.mapleader = vim.g.mapleader or "\\" -- the test helper expands <leader> in every map it reads

local real_system = vim.system
local saved_jar = GLOBALS.COOKIES_JAR_FILE
local dirs = {}

-- Writes text to a real file. The curl double uses it for the header and body files that curl would write.
local function write_real(path, text)
  local file = assert(io.open(path, "w"))
  file:write(text)
  file:close()
end

local function flag_values(cmd)
  local values, previous = {}, nil
  for _, arg in ipairs(cmd) do
    if previous then values[previous] = arg end
    previous = arg
  end
  return values
end

-- Replaces the curl process: it writes the reply of the URL to the files that the command names, then reports success.
local function stub_curl(replies)
  replace(vim, "system", function(cmd, _, on_exit)
    local reply = replies[cmd[#cmd]] or replies["*"] or {}
    local flags = flag_values(cmd)
    if flags["-D"] then write_real(flags["-D"], reply.headers or "") end
    if flags["-o"] then write_real(flags["-o"], reply.body or "") end
    if flags["--cookie-jar"] then write_real(flags["--cookie-jar"], reply.cookies or "") end
    local result = { code = 0, signal = 0, stdout = '{ "response_code": 200 }', stderr = "" }
    if on_exit then on_exit(result) end
    return {
      wait = function()
        return result
      end,
      kill = function() end,
    }
  end)
end

-- Writes a file of the given name in a new temporary folder, and opens it, so its filetype is detected as on disk.
local function open_file(name, lines)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  dirs[#dirs + 1] = dir
  local path = dir .. "/" .. name
  write_real(path, table.concat(lines, "\n") .. "\n")
  vim.cmd.edit(path)
  return vim.api.nvim_get_current_buf()
end

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function mapped(lhs, mode)
  return vim.fn.maparg(lhs, mode or "n") ~= ""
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

local function close_floating_windows()
  for _, win in ipairs(floating_windows()) do
    vim.api.nvim_win_close(win, true)
  end
end

-- Opens the result window for one request, with the reply the curl double writes, and returns both buffers.
local function run_with_result_window(lines)
  stub_curl {
    ["*"] = { headers = "HTTP/1.1 200 OK\nX-Kx: yes\nContent-Type: text/plain\n\n", body = "hello", code = 0 },
  }
  local http_buf = h.create_buf(lines, "test.http")
  require("kulala").run_all()
  -- waits for the window itself: the window is what the tests use, and it opens when the reply arrives
  vim.wait(3000, function()
    local buf = UI.get_kulala_buffer()
    return buf and #vim.fn.win_findbuf(buf) > 0
  end, 10)
  local kulala_buf = UI.get_kulala_buffer()
  assert.is_not_nil(kulala_buf, "the result window should be open")
  return http_buf, kulala_buf
end

local THREE_REQUESTS = {
  "GET https://example.test/one",
  "###",
  "GET https://example.test/two",
  "###",
  "GET https://example.test/three",
}

describe("keymaps and where they apply (integration)", function()
  before_each(function()
    h.delete_all_maps()
    -- a response that an earlier spec left behind would end the wait for this spec's run before its window opens
    DB.global_data.responses = {}
  end)

  after_each(function()
    vim.system = real_system
    GLOBALS.COOKIES_JAR_FILE = saved_jar
    close_floating_windows()
    h.delete_all_maps()
    h.delete_all_bufs()
    for _, dir in ipairs(dirs) do
      vim.fn.delete(dir, "rf")
    end
    dirs = {}
    DB.global_data.responses = {}
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: lsp.keymaps decides whether the K hover key is mapped
  it("maps K in an http buffer only when lsp.keymaps is true", function()
    local cases = { { setting = false, mapped = false }, { setting = true, mapped = true } }
    for _, case in ipairs(cases) do
      h.delete_all_maps()
      pcall(vim.api.nvim_del_augroup_by_name, "Kulala filetype setup for *.http")
      CONFIG.setup { lsp = { keymaps = case.setting } }

      local buf = open_file("status.http", { "GET http://localhost:3001/status" })

      ---@param map vim.api.keyset.get_keymap
      local k = vim.iter(vim.api.nvim_buf_get_keymap(buf, "n")):find(function(map)
        return map.lhs == "K"
      end)
      -- The default row: Neovim's own LSP default maps K, and Kulala maps nothing (its K is described as "Hover")
      if case.mapped then
        assert.equal("Hover", k and k.desc)
      else
        assert.equal("vim.lsp.buf.hover()", k and k.desc)
      end
    end
    CONFIG.setup()
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: The n and p keys jump between requests in an http buffer
  it("moves the cursor from request two to request three when n is pressed", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    local buf = open_file("requests.http", THREE_REQUESTS)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })

    h.send_keys("n")

    assert.are.equal(buf, vim.api.nvim_get_current_buf())
    assert.are.equal(5, vim.api.nvim_win_get_cursor(0)[1])
    assert.is_true(lines_of(buf)[5]:find("/three", 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: The n and p keys jump between requests in an http buffer
  it("moves the cursor from request two to request one when p is pressed", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    open_file("requests.http", THREE_REQUESTS)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })

    h.send_keys("p")

    assert.are.equal(1, vim.api.nvim_win_get_cursor(0)[1])
    assert.is_true(lines_of(0)[1]:find("/one", 1, true) ~= nil)
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: The j key opens the cookies jar for editing
  it("opens the existing cookies jar file in a buffer for editing when j is pressed", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    dirs[#dirs + 1] = dir
    local jar = dir .. "/cookies.txt"
    write_real(jar, "# Netscape HTTP Cookie File\n")
    GLOBALS.COOKIES_JAR_FILE = jar
    h.create_buf({ "GET https://example.test/status" }, "test.http")

    h.send_keys("j")

    assert.are.equal(jar, vim.api.nvim_buf_get_name(0))
    assert.are.same({ "# Netscape HTTP Cookie File" }, lines_of(0))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Global keys are mapped only when global_keymaps is on
  it("leaves the global send key unmapped while global_keymaps is at its default", function()
    CONFIG.setup {}

    assert.is_false(mapped("<leader>Rs"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Global keys are mapped only when global_keymaps is on
  it("maps the global send key when global_keymaps is true", function()
    CONFIG.setup { global_keymaps = true }

    assert.is_true(mapped("<leader>Rs"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Global keys sit under leader R unless global_keymaps_prefix changes it
  it("maps the global send key under leader R when the prefix is left at its default", function()
    CONFIG.setup { global_keymaps = true }

    assert.is_true(mapped("<leader>Rs"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Global keys sit under leader R unless global_keymaps_prefix changes it
  it("maps the global send key under the prefix kx and not under leader R when the prefix is kx", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "kx" }

    assert.is_true(mapped("kxs"))
    assert.is_false(mapped("<leader>Rs"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Keys with a filetype work only in http and rest buffers
  it("opens the parsed request in a floating window when i is pressed in an http buffer", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    open_file("request.http", { "GET https://example.test/status" })
    local before = #floating_windows()

    h.send_keys("i")

    assert.is_true(#floating_windows() > before)
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Keys with a filetype work only in http and rest buffers
  it("opens the parsed request in a floating window when i is pressed in a rest buffer", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    open_file("request.rest", { "GET https://example.test/status" })
    local before = #floating_windows()

    h.send_keys("i")

    assert.is_true(#floating_windows() > before)
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Keys with a filetype work only in http and rest buffers
  it("opens no floating window when i is pressed in a json buffer", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    open_file("request.json", { '{ "url": "https://example.test/status" }' })
    local before = #floating_windows()

    h.send_keys("i")

    assert.are.equal(before, #floating_windows())
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Custom global keys add to, replace or disable the default keys
  it("keeps the default send key mapped and maps the custom key when a second key is added", function()
    CONFIG.setup { global_keymaps = { ["Second send key"] = { "kz", function() end, mode = { "n", "v" } } } }

    assert.is_true(mapped("<leader>Rs"))
    assert.is_true(mapped("kz"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Custom global keys add to, replace or disable the default keys
  it("unmaps the default send key and maps the custom key when the default send key is replaced", function()
    CONFIG.setup { global_keymaps = { ["Send request"] = { "kz", function() end, mode = { "n", "v" } } } }

    assert.is_false(mapped("<leader>Rs"))
    assert.is_true(mapped("kz"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Custom global keys add to, replace or disable the default keys
  it("unmaps both the default send key and the custom key when the default send key is disabled", function()
    CONFIG.setup { global_keymaps = { ["Send request"] = false } }

    assert.is_false(mapped("<leader>Rs"))
    assert.is_false(mapped("kz"))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Result window keys do nothing in an http buffer
  it("leaves the result window pane unchanged when H is pressed in the http buffer", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    local http_buf, kulala_buf = run_with_result_window { "GET https://example.test/status" }
    local lines_before = lines_of(kulala_buf)
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(http_buf)[1])

    h.send_keys("H")

    assert.are.equal("body", CONFIG.get().default_view)
    assert.are.same(lines_before, lines_of(kulala_buf))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: Turning off kulala_keymaps removes the result window keys
  it("leaves the result window pane unchanged when H is pressed there with kulala_keymaps off", function()
    CONFIG.setup { kulala_keymaps = false }
    local _, kulala_buf = run_with_result_window { "GET https://example.test/status" }
    local lines_before = lines_of(kulala_buf)
    vim.api.nvim_set_current_win(vim.fn.win_findbuf((assert(kulala_buf)) --[[@as integer]])[1])

    h.send_keys("H")

    assert.are.equal("body", CONFIG.get().default_view)
    assert.are.same(lines_before, lines_of(kulala_buf))
  end)

  -- @scenario specs/behaviours/editor-keymaps.feature: kulala_keymaps_prefix puts a prefix before the result window keys
  it("shows the headers pane when kx and then H are pressed in the result window", function()
    CONFIG.setup { kulala_keymaps_prefix = "kx" }
    local _, kulala_buf = run_with_result_window { "GET https://example.test/status" }
    vim.api.nvim_set_current_win(vim.fn.win_findbuf((assert(kulala_buf)) --[[@as integer]])[1])

    h.send_keys("kxH")

    assert.are.equal("headers", CONFIG.get().default_view)
    ---@param line string
    assert.is_true(vim.iter(lines_of(kulala_buf)):any(function(line)
      return line:find("X-Kx: yes", 1, true) ~= nil
    end))
  end)
end)
