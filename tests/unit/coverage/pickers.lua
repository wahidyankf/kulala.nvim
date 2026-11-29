-- Picker doubles for the unit coverage of the UI managers (environments, requests and auth configurations).
-- A picker plugin is present when its module name maps to a double, and absent otherwise: its require fails.
-- Loading a manager afresh lets its load-time checks see the chosen set. The restore function puts every module back.
local M = {}

local PICKER_MODULES = {
  "telescope",
  "telescope.actions",
  "telescope.actions.state",
  "telescope.config",
  "telescope.finders",
  "telescope.pickers",
  "telescope.previewers",
  "snacks.picker",
  "fzf-lua",
  "fzf-lua.previewer.builtin",
}

-- Loads the manager afresh with the picker modules in `present` installed (name -> double). Returns the manager and
-- the function that restores the modules.
M.load = function(manager_name, present)
  local saved = {}
  for _, name in ipairs(PICKER_MODULES) do
    saved[name] = { loaded = package.loaded[name], preload = package.preload[name] }
    package.loaded[name] = present[name]
    package.preload[name] = present[name] == nil and function()
      error("picker not installed: " .. name, 0)
    end or nil
  end

  local manager_saved = package.loaded[manager_name]
  package.loaded[manager_name] = nil
  local ok, manager = pcall(require, manager_name)
  package.loaded[manager_name] = manager_saved
  if not ok then error(manager, 0) end

  return manager,
    function()
      for _, name in ipairs(PICKER_MODULES) do
        package.loaded[name] = saved[name].loaded
        package.preload[name] = saved[name].preload
      end
    end
end

-- snacks.picker: a callable that records each picker spec it is given.
M.snacks = function(ui_select)
  local record = { specs = {} }
  local picker = { config = {
    get = function()
      return { ui_select = ui_select }
    end,
  } }
  record.module = setmetatable(picker, {
    __call = function(_, spec)
      table.insert(record.specs, spec)
    end,
  })
  return record
end

-- telescope: the modules of one picker. The record holds the picker spec, the selection, the callbacks and closes.
M.telescope = function()
  local record = { closed = {}, maps = {}, selection = nil, found = false, spec = nil, select_default = nil }
  record.modules = {
    ["telescope"] = {},
    ["telescope.actions"] = {
      close = function(prompt_bufnr)
        table.insert(record.closed, prompt_bufnr)
      end,
      select_default = {
        replace = function(_, fn)
          record.select_default = fn
        end,
      },
    },
    ["telescope.actions.state"] = {
      get_selected_entry = function()
        return record.selection
      end,
    },
    ["telescope.config"] = { values = {
      generic_sorter = function()
        return {}
      end,
    } },
    ["telescope.finders"] = {
      new_table = function(spec)
        return spec
      end,
    },
    ["telescope.pickers"] = {
      new = function(_, spec)
        record.spec = spec
        return {
          find = function()
            record.found = true
            if spec.attach_mappings then
              spec.attach_mappings(1, function(mode, key, fn)
                record.maps[key] = { mode = mode, fn = fn }
              end)
            end
          end,
        }
      end,
    },
    ["telescope.previewers"] = {
      new_buffer_previewer = function(spec)
        return spec
      end,
    },
  }
  return record
end

-- fzf-lua: the entries and options of fzf_exec, and a previewer base class that extends like fzf-lua's.
M.fzf = function()
  local record = { entries = nil, opts = nil }
  local base = {}
  base.new = function(self)
    return self
  end
  base.extend = function(self)
    local cls = { super = self }
    cls.__index = cls
    return cls
  end
  record.modules = {
    ["fzf-lua"] = {
      fzf_exec = function(entries, opts)
        record.entries, record.opts = entries, opts
      end,
    },
    ["fzf-lua.previewer.builtin"] = { base = base },
  }
  return record
end

return M
