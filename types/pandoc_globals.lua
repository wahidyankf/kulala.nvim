---@meta
-- The globals that pandoc gives a Lua filter or custom writer; scripts/pandoc runs inside pandoc. Only the parts that
-- the scripts use are named.

---@class kulala.pandoc.Version
---@field must_be_at_least fun(self: kulala.pandoc.Version, version: string, error_message?: string)

---@class kulala.pandoc.utils
---@field stringify fun(element: any): string
---@field type fun(element: any): string

---@class kulala.pandoc.scaffolding
---@field Writer table

---@class kulala.pandoc
---@field layout table
---@field utils kulala.pandoc.utils
---@field scaffolding kulala.pandoc.scaffolding
---@field write fun(document: table, format: string): string
---@field read fun(text: string, format: string): { blocks: table }
---@field Pandoc fun(blocks: table): table
---@field List fun(items?: table): table
---@field Str fun(text: string): table

---@type kulala.pandoc.Version
PANDOC_VERSION = nil

---@type kulala.pandoc
pandoc = nil
