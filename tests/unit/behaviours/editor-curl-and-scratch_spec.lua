-- Unit binding for editor-curl-and-scratch.feature.
-- Behaviour unit specs. Hermetic: every boundary is a double for one test (see tests/unit/README.md).
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local DEFAULTS = require("kulala.config.defaults")
local GLOBALS = require("kulala.globals")
local KEYMAPS = require("kulala.config.keymaps")
require("kulala") -- loads the plugin modules now, before the hermetic unit helper is installed

-- The scratchpad is opened by `:e`, which fires BufNewFile autocommands that the test host's lazy loader answers by
-- reading the environment. This double opens the same named buffer without those events; the real command is covered at
-- the integration level (tests/functional/behaviours/editor-curl-and-scratch_spec.lua).
local real_cmd = vim.cmd
local function open_named_buffer(command)
  local name = command:match("^e (.+)$")
  if name ~= GLOBALS.SCRATCHPAD_ID then return real_cmd(command) end
  local buf = vim.fn.bufnr(name)
  if buf == -1 then
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(buf)
    real_cmd("noautocmd file " .. name) -- renames the buffer without the rename events
  end
  vim.api.nvim_set_current_buf(buf)
  D.bufs[#D.bufs + 1] = buf
end

-- A key press runs through the real keymaps: "x" executes the typed keys before the call returns.
local function press(keys)
  vim.api.nvim_feedkeys(keys, "mx", false)
end

local function has(text, part)
  return text:find(part, 1, true) ~= nil
end

local function messages_have(text)
  return vim.iter(D.messages):any(function(m)
    return m == text
  end)
end

-- The global keymaps are the ones the defaults name, so only the keymaps that this file creates are removed.
local KEYMAP_NAMES = vim.tbl_keys(KEYMAPS.default_global_keymaps)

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

-- An in-memory clipboard provider, so the + register needs no display or xclip.
local clipboard = { ["+"] = { "" }, ["*"] = { "" } }
local saved_clipboard
local function use_memory_clipboard()
  saved_clipboard = vim.g.clipboard
  vim.g.clipboard = {
    name = "in-memory (unit)",
    copy = {
      ["+"] = function(lines)
        clipboard["+"] = lines
      end,
      ["*"] = function(lines)
        clipboard["*"] = lines
      end,
    },
    paste = {
      ["+"] = function()
        return { clipboard["+"], "v" }
      end,
      ["*"] = function()
        return { clipboard["*"], "v" }
      end,
    },
    cache_enabled = 0,
  }
end

-- Opens a scratch buffer named as an .http file, so the http keymaps apply to it, and makes it current.
local function open_http(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. ".http")
  vim.api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = "http"
  DB.set_current_buffer(buf)
  return buf
end

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

describe("editor curl and scratchpad", function()
  before_each(function()
    D.install()
    rawset(vim, "cmd", open_named_buffer)
    CONFIG.set { debug = 3 }
    CONFIG.get().scratchpad_default_contents = vim.deepcopy(DEFAULTS.ui.scratchpad_default_contents)
    use_memory_clipboard()
  end)

  after_each(function()
    drop_global_keymaps()
    CONFIG.set { global_keymaps = false }
    KEYMAPS.setup_global_keymaps()
    vim.api.nvim_create_augroup("Kulala filetype setup for *.rest", { clear = true })
    rawset(vim, "cmd", real_cmd)
    D.reset()
    vim.g.clipboard = saved_clipboard
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: The b key opens a scratchpad filled with the default contents
  it("opens an unsaved http scratchpad filled with the default contents when b is pressed", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    open_http { "GET https://example.test/status" }

    press("b")

    local buf = vim.api.nvim_get_current_buf()
    D.bufs[#D.bufs + 1] = buf
    assert.are.equal(GLOBALS.SCRATCHPAD_ID, vim.api.nvim_buf_get_name(buf))
    assert.are.equal("http", vim.bo[buf].filetype)
    assert.are.same(DEFAULTS.ui.scratchpad_default_contents, lines_of(buf))
    assert.is_true(vim.bo[buf].modified)
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: scratchpad_default_contents sets the text of a new scratchpad
  it(
    "fills the new scratchpad with the line GET https://example.test/status set by scratchpad_default_contents",
    function()
      set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
      CONFIG.get().scratchpad_default_contents = { "GET https://example.test/status" }
      open_http { "GET https://example.test/other" }

      press("b")

      local buf = vim.api.nvim_get_current_buf()
      D.bufs[#D.bufs + 1] = buf
      assert.are.same({ "GET https://example.test/status" }, lines_of(buf))
    end
  )

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: The c key copies the request under the cursor as a cURL command
  it(
    "copies the POST request with its URL, X-Trace header and JSON body as a cURL command when c is pressed",
    function()
      set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
      open_http { "POST https://example.test/items", "X-Trace: abc", "", '{"a": 1}' }
      vim.api.nvim_win_set_cursor(0, { 1, 0 })

      press("c")

      local clip = vim.fn.getreg("+")
      assert.is_true(has(clip, "curl"), clip)
      assert.is_true(has(clip, "-X " .. vim.fn.shellescape("POST")), clip)
      assert.is_true(has(clip, "https://example.test/items"), clip)
      assert.is_true(has(clip, "X-Trace: abc") or has(clip, "X-Trace:abc"), clip)
      assert.is_true(has(clip, '{"a": 1}'), clip)
    end
  )

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: Copy as cURL includes a body that is within max_request_size
  it("includes the 16-byte body in the cURL command when max_request_size is 1024", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    CONFIG.get().ui.max_request_size = 1024
    local body = "name=kulala-body"
    assert.are.equal(16, #body)
    open_http { "POST https://example.test/items", "", body }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    press("c")

    assert.is_true(has(vim.fn.getreg("+"), body), vim.fn.getreg("+"))
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: The C key pastes a cURL command from the clipboard as a request
  it("writes the request line POST https://example.test/items and the header x-trace: abc for C", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    vim.fn.setreg("+", 'curl -X POST https://example.test/items -H "X-Trace: abc"')
    open_http {}

    press("C")

    local lines = lines_of(0)
    assert.is_true(
      ---@param line string
      vim.iter(lines):any(function(line)
        return line:find("^POST https://example%.test/items") ~= nil
      end),
      vim.inspect(lines)
    )
    assert.is_true(
      ---@param line string
      vim.iter(lines):any(function(line)
        return line:lower() == "x-trace: abc"
      end),
      vim.inspect(lines)
    )
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: Clipboard text that is not a cURL command shows a parse error
  it("shows the parse error and leaves the buffer unchanged when the clipboard is not a cURL command", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    vim.fn.setreg("+", "hello world")
    local buf = open_http { "# keep this note" }

    press("C")

    assert.is_true(messages_have("Failed to parse curl command"))
    assert.are.same({ "# keep this note" }, lines_of(buf))
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: Copy with no request under the cursor shows No request found
  it("shows No request found and leaves the clipboard unchanged when the cursor is on a blank line", function()
    set_keymaps { global_keymaps = true, global_keymaps_prefix = "" }
    vim.fn.setreg("+", "sentinel")
    open_http { "" }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    press("c")

    assert.is_true(messages_have("No request found"))
    assert.are.equal("sentinel", vim.fn.getreg("+"))
  end)
end)
