---@meta
-- The globals that the plugin's Lua script engine gives a pre-request or post-request script
-- (lua/kulala/parser/scripts/engines/lua/init.lua). Only the fields that the script fixtures use are named.

---@class kulala.script.Request
---@field environment table<string, string|number>

---@class kulala.script.Client
---@field global table<string, string|number>

---@type kulala.script.Request
request = nil

---@type kulala.script.Client
client = nil
