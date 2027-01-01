-- Integration binding for editor-curl-and-scratch.feature.
-- The real keymaps, buffers, clipboard register and body files run on this machine. Only the curl process is replaced,
-- so no request leaves the machine.
local CONFIG = require("kulala.config")
local DEFAULTS = require("kulala.config.defaults")
local GLOBALS = require("kulala.globals")
local h = require("test_helper")
local replace = require("test_helper.replace").replace

vim.g.mapleader = vim.g.mapleader or "\\" -- the test helper expands <leader> in every map it reads

local real_print = vim.print
local logs = {}

local function capture_logs()
  logs = {}
  replace(vim, "print", function(...)
    for _, value in ipairs { ... } do
      table.insert(logs, tostring(value))
    end
  end)
end

local function logged(text)
  return vim.iter(logs):any(function(message)
    return message == text
  end)
end

local function has(text, part)
  return text:find(part, 1, true) ~= nil
end

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

describe("editor curl and scratchpad (integration)", function()
  before_each(function()
    h.delete_all_maps()
    capture_logs()
  end)

  after_each(function()
    vim.print = real_print
    h.delete_all_maps()
    h.delete_all_bufs()
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: The b key opens a scratchpad filled with the default contents
  it("opens an unsaved http buffer filled with the default scratchpad contents when b is pressed", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    h.create_buf({ "GET https://example.test/status" }, "test.http")

    h.send_keys("b")

    local buf = vim.api.nvim_get_current_buf()
    assert.are.equal(GLOBALS.SCRATCHPAD_ID, vim.api.nvim_buf_get_name(buf))
    assert.are.equal("http", vim.bo[buf].filetype)
    assert.are.same(DEFAULTS.ui.scratchpad_default_contents, lines_of(buf))
    assert.is_true(vim.bo[buf].modified)
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: scratchpad_default_contents sets the text of a new scratchpad
  it(
    "fills the new scratchpad with the line GET https://example.test/status set by scratchpad_default_contents",
    function()
      CONFIG.setup {
        global_keymaps = true,
        global_keymaps_prefix = "",
        ui = { scratchpad_default_contents = { "GET https://example.test/status" } },
      }
      h.create_buf({ "GET https://example.test/other" }, "test.http")

      h.send_keys("b")

      assert.are.same({ "GET https://example.test/status" }, lines_of(vim.api.nvim_get_current_buf()))
    end
  )

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: The c key copies the request under the cursor as a cURL command
  it(
    "copies the POST request with its URL, X-Trace header and JSON body as a cURL command when c is pressed",
    function()
      CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
      h.create_buf({ "POST https://example.test/items", "X-Trace: abc", "", '{"a": 1}' }, "test.http")
      vim.api.nvim_win_set_cursor(0, { 1, 0 })

      h.send_keys("c")

      local clip = vim.fn.getreg("+")
      assert.is_true(has(clip, "-X " .. vim.fn.shellescape("POST")), clip)
      assert.is_true(has(clip, "https://example.test/items"), clip)
      assert.is_true(has(clip, "X-Trace: abc") or has(clip, "X-Trace:abc"), clip)
      assert.is_true(has(clip, '{"a": 1}'), clip)
    end
  )

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: Copy as cURL includes a body that is within max_request_size
  it("includes the 16-byte body in the cURL command when max_request_size is 1024", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "", ui = { max_request_size = 1024 } }
    local body = "name=kulala-body"
    assert.are.equal(16, #body)
    h.create_buf({ "POST https://example.test/items", "", body }, "test.http")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    h.send_keys("c")

    assert.is_true(has(vim.fn.getreg("+"), body), vim.fn.getreg("+"))
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: The C key pastes a cURL command from the clipboard as a request
  it("writes the request line POST https://example.test/items and the header x-trace: abc for C", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    vim.fn.setreg("+", 'curl -X POST https://example.test/items -H "X-Trace: abc"')
    h.create_buf({}, "test.http")

    h.send_keys("C")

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
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    vim.fn.setreg("+", "hello world")
    h.create_buf({ "# keep this note" }, "test.http")

    h.send_keys("C")

    assert.is_true(logged("Failed to parse curl command"), vim.inspect(logs))
    assert.are.same({ "# keep this note" }, lines_of(0))
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: Copy with no request under the cursor shows No request found
  it("shows No request found and leaves the clipboard unchanged when the cursor is on a blank line", function()
    CONFIG.setup { global_keymaps = true, global_keymaps_prefix = "" }
    vim.fn.setreg("+", "sentinel")
    h.create_buf({ "" }, "test.http")

    h.send_keys("c")

    assert.is_true(logged("No request found"), vim.inspect(logs))
    assert.are.equal("sentinel", vim.fn.getreg("+"))
  end)
end)
