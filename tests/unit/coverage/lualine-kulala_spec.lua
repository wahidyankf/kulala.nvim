local Config = require("kulala.config")

local assert = require("luassert")

-- Stands in for the lualine component base class that the Kulala component inherits from.
local created_highlights = {}

local Base = {}

function Base.extend(parent)
  return setmetatable({ super = parent }, { __index = parent })
end

function Base.init(self, options)
  self.options = options or {}
end

function Base.create_hl(_, def, name)
  table.insert(created_highlights, { def = def, name = name })
  return name
end

function Base.get_default_hl()
  return "%#LualineDefault#"
end

function Base.format_hl(_, hl)
  return "%#" .. hl .. "#"
end

describe("lualine kulala component", function()
  local ICON = "*kulala*"
  local snapshot, saved_component, saved_lualine, Component, bufnr

  before_each(function()
    snapshot = assert:snapshot()
    saved_component = package.loaded["lualine.components.kulala"]
    saved_lualine = package.loaded["lualine_require"]
    created_highlights = {}
    package.loaded["lualine_require"] = {
      require = function()
        return Base
      end,
    }
    stub(Config, "get", function()
      return { icons = { lualine = ICON }, default_env = "dev" }
    end)
    package.loaded["lualine.components.kulala"] = nil
    Component = require("lualine.components.kulala")
    bufnr = nil
  end)

  after_each(function()
    snapshot:revert()
    package.loaded["lualine.components.kulala"] = saved_component
    package.loaded["lualine_require"] = saved_lualine
    vim.g.kulala_selected_env = nil
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
  end)

  local function scratch_buffer(filetype)
    bufnr = vim.api.nvim_create_buf(false, true)
    local saved_ignore = vim.o.eventignore
    vim.o.eventignore = "FileType"
    vim.bo[bufnr].filetype = filetype
    vim.o.eventignore = saved_ignore
    return bufnr
  end

  describe("init", function()
    it("uses the Kulala icon and colour when the options leave them out", function()
      local component = setmetatable({}, { __index = Component })

      component:init {}

      assert.equal(ICON, component.icon)
      assert.same({ fg = "#10B1FE" }, created_highlights[1].def)
      assert.equal("Rest", created_highlights[1].name)
      assert.equal("Rest", component.highlight_color)
    end)

    it("keeps the icon and colour it was given", function()
      local component = setmetatable({}, { __index = Component })

      component:init { icon = "*", fg = "#FFFFFF" }

      assert.equal("*", component.icon)
      assert.same({ fg = "#FFFFFF" }, created_highlights[1].def)
    end)
  end)

  describe("apply_icon", function()
    it("prefixes the status with the coloured icon and the default highlight", function()
      local component = setmetatable(
        { status = "ready", icon = "*", highlight_color = "Rest" },
        { __index = Component }
      )

      component:apply_icon()

      assert.equal("%#Rest#* %#LualineDefault#ready", component.status)
    end)
  end)

  describe("update_status", function()
    it("shows the selected environment in an http buffer", function()
      local buf = scratch_buffer("http")
      vim.g.kulala_selected_env = "staging"

      assert.equal("staging", vim.api.nvim_buf_call(buf, Component.update_status))
    end)

    it("shows the default environment in an http buffer when none is selected", function()
      local buf = scratch_buffer("http")

      assert.equal("dev", vim.api.nvim_buf_call(buf, Component.update_status))
    end)

    it("shows nothing outside an http buffer", function()
      local buf = scratch_buffer("text")
      vim.g.kulala_selected_env = "staging"

      assert.equal("", vim.api.nvim_buf_call(buf, Component.update_status))
    end)
  end)
end)
