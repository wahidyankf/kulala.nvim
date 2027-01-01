-- Writes docs/docs/index.md, the table of contents that the Vimdoc build turns into kulala.index.txt.
-- It reads docs/sidebars.ts line by line. Each category is one object at the top of defaultSidebar, and the keys inside
-- an object may come in any order: a section is opened by its opening brace, not by its label line.
local path = "docs/sidebars.ts"
local toc_path = "docs/docs/index.md"

local sidebars = io.open(path, "r")

if not sidebars then return end

local sections = {}
local function section()
  return {
    label = "",
    description = "",
    items = {},
  }
end

print("Generating Table of Contents...")

local current_section = nil
local is_items = false

for line in sidebars:lines() do
  if line:match("^    {%s*$") then
    current_section = section()
    table.insert(sections, current_section)
    is_items = false
  elseif current_section ~= nil then
    -- Lines before the first category are the sidebar's header and carry no section, so they are skipped.
    if line:match("^%s*label:") then
      current_section.label = line:match("^%s*label: ['\"](.*)['\"]")
    elseif line:match("^%s*description:") then
      current_section.description = line:match("^%s*description: [\"'](.*)[\"']")
    elseif line:match("^%s*items:") then
      is_items = true
    elseif is_items and line:match("^%s*%]") then
      is_items = false
    elseif is_items then
      local item = line:match("^%s*[\"'](.*)[\"']")
      if item then table.insert(current_section.items, item) end
    end
  end
end

sidebars:close()

local template = [[
# Kulala.nvim Documentation

## Table of Contents

]]

for _, category in ipairs(sections) do
  template = template .. "### " .. category.label .. " - "
  template = template .. category.description .. "\n\n"

  for _, item in ipairs(category.items) do
    local file = item:match("/(.*)") .. ".txt"
    local title = file:gsub("-", " "):gsub("^%l", string.upper)
    template = template .. ("- %s [%s](%s)\n\n"):format(title, title, file)
  end
end

local out = io.open(toc_path, "w") --[[@as file*]]
out:write(template)
out:close()
