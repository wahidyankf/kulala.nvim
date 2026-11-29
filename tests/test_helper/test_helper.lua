local asserts = require("test_helper.asserts")
local stubs = require("test_helper.stubs")
local ui = require("test_helper.ui")

-- The editor's own print, captured before any spec stubs vim.print. The Logger and the message history use it.
local real_print = vim.print

-- Hermetic clipboard: an in-memory provider for the "+" and "*" registers, so no xclip or display is needed.
local clipboard = { ["+"] = { "" }, ["*"] = { "" } }
vim.g.clipboard = {
  name = "in-memory (tests)",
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

return vim.tbl_extend("error", ui, stubs, asserts, { real_print = real_print })
