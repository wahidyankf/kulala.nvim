-- End-to-end examples for specs/behaviours/editor-curl-and-scratch.feature, the scenarios that copy a request as cURL and
-- paste a cURL command. The + register is served by a real clipboard program: its copy command writes what the plugin
-- gives it to a file in a scratch folder, and its paste command reads that file back. So the clipboard a user would see
-- is the file the test reads. The keys are pressed as a user presses them, in this Neovim.
local helper = require("e2e.helper")
local support = require("e2e.http_support")

-- Presses keys in the current window, as the user does.
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

describe("end-to-end: scratchpad and cURL copy and paste", function()
  local folder, clipboard_file

  before_each(function()
    helper.fresh_state { global_keymaps = true, global_keymaps_prefix = "" }
    -- The pinned Neovim reads g:clipboard once, when it is asked for the provider, and keeps the commands it read. So
    -- each test asks again after it sets g:clipboard, and the folder stays for the rest of the file: a later test's
    -- commands still reach a folder that exists. Neovim removes its own temporary folders when it exits.
    if not clipboard_file then clipboard_file = support.scratch() .. "/clipboard.txt" end
    vim.fn.delete(clipboard_file)
    vim.g.clipboard = {
      name = "kulala-e2e-file",
      copy = { ["+"] = { "sh", "-c", "cat > " .. clipboard_file }, ["*"] = { "sh", "-c", "cat > " .. clipboard_file } },
      paste = {
        ["+"] = { "sh", "-c", "cat " .. clipboard_file .. " 2>/dev/null" },
        ["*"] = { "sh", "-c", "cat " .. clipboard_file .. " 2>/dev/null" },
      },
      cache_enabled = 0,
    }
    vim.fn["provider#clipboard#Executable"]()
  end)

  after_each(function()
    vim.g.clipboard = nil
    helper.finish(nil, folder)
    folder = nil
  end)

  ---Returns the text the clipboard file holds, without the line end a copy may add.
  ---@return string
  local function clipboard_text()
    return vim.trim(support.read(clipboard_file) or "")
  end

  ---@return string[] the lines of the current buffer
  local function buffer_lines()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: The c key copies the request under the cursor as a cURL command
  it("copies the POST request, its URL, header and JSON body as cURL when c is pressed", function()
    folder = helper.open_http_file { "POST https://example.test/items", "X-Trace: abc", "", '{"a": 1}' }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    press("c")

    local copied = clipboard_text()
    assert.is_truthy(copied:find("-X 'POST'", 1, true), copied)
    assert.is_truthy(copied:find("https://example.test/items", 1, true), copied)
    assert.is_truthy(copied:find("X-Trace: abc", 1, true) or copied:find("X-Trace:abc", 1, true), copied)
    assert.is_truthy(copied:find('{"a": 1}', 1, true), copied)
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: Copy as cURL includes a body that is within max_request_size
  it("includes the 16-byte body in the cURL command when max_request_size is 1024", function()
    helper.fresh_state { global_keymaps = true, global_keymaps_prefix = "", ui = { max_request_size = 1024 } }
    local body = "name=kulala-body"
    assert.are.equal(16, #body)
    folder = helper.open_http_file { "POST https://example.test/items", "", body }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    press("c")

    assert.is_truthy(clipboard_text():find(body, 1, true), clipboard_text())
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: The C key pastes a cURL command from the clipboard as a request
  it("writes the request line POST https://example.test/items and the header x-trace: abc for C", function()
    vim.fn.setreg("+", 'curl -X POST https://example.test/items -H "X-Trace: abc"')
    folder = helper.open_http_file { "" }

    press("C")

    local lines = buffer_lines()
    assert.is_truthy(
      ---@param line string
      vim.iter(lines):any(function(line)
        return line:find("^POST https://example%.test/items") ~= nil
      end),
      vim.inspect(lines)
    )
    assert.is_truthy(
      ---@param line string
      vim.iter(lines):any(function(line)
        return line:lower() == "x-trace: abc"
      end),
      vim.inspect(lines)
    )
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: Clipboard text that is not a cURL command shows a parse error
  it("shows the parse error and leaves the buffer unchanged when the clipboard is not a cURL command", function()
    vim.fn.setreg("+", "hello world")
    folder = helper.open_http_file { "# keep this note" }
    local notices = helper.record_log()

    press("C")

    helper.restore_log()
    assert.is_truthy(
      ---@param notice kulala.test.Notice
      vim.iter(notices):any(function(notice)
        return notice.message == "Failed to parse curl command"
      end),
      vim.inspect(notices)
    )
    assert.are.same({ "# keep this note" }, buffer_lines())
  end)

  -- @scenario specs/behaviours/editor-curl-and-scratch.feature: Copy with no request under the cursor shows No request found
  it("shows No request found and leaves the clipboard unchanged when the cursor is on a blank line", function()
    vim.fn.setreg("+", "sentinel")
    folder = helper.open_http_file { "" }
    local notices = helper.record_log()

    press("c")

    helper.restore_log()
    assert.is_truthy(
      ---@param notice kulala.test.Notice
      vim.iter(notices):any(function(notice)
        return notice.message == "No request found"
      end),
      vim.inspect(notices)
    )
    assert.are.equal("sentinel", clipboard_text())
    assert.are.equal("sentinel", vim.fn.getreg("+"))
  end)
end)
