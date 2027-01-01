-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT_PARSER = require("kulala.parser.document")
local FS = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local INTERNAL = require("kulala.internal_processing")
local REQUEST_PARSER = require("kulala.parser.request")

-- Hermetic: the file system is an in-memory table behind the fs.lua wrappers, the environment is empty except for the
-- http-client.env.json table a test sets, and the messages the user sees are captured from vim.print. The real parser,
-- request, document and response code run unchanged.
local ROOT_FILE = "/work/api/req.http"

local function doc(...)
  return table.concat({ ... }, "\n")
end

describe("HTTP response capture into environment variables", function()
  local snapshot, files, json_files, shown, temp_count, restore_options

  local function new_temp(content)
    temp_count = temp_count + 1
    local path = "/unit/tmp/unit-temp-" .. temp_count
    files[path] = content or ""
    return path
  end

  local function handle_for(path)
    return {
      path = path,
      write = function(self, chunk)
        files[self.path] = (files[self.path] or "") .. chunk
        return self
      end,
      close = function()
        return true
      end,
    }
  end

  -- Sets a CONFIG option for this test only; after_each puts the previous value back.
  -- Sets the http-client.env.json content that the real environment parser reads for this test.
  before_each(function()
    snapshot = assert:snapshot()
    files, json_files, shown, temp_count, restore_options = {}, {}, {}, 0, {}
    DB.data = nil
    vim.g.kulala_selected_env = "dev"

    stub(vim, "print", function(message)
      table.insert(shown, message)
    end)
    stub(vim.fn, "environ", function()
      return {}
    end)
    stub(FS, "read_file", function(path)
      return files[path]
    end)
    stub(FS, "file_exists", function(path)
      return files[path] ~= nil
    end)
    stub(FS, "write_file", function(path, content)
      files[path] = content
      return true
    end)
    stub(FS, "copy_file", function(source, destination)
      files[destination] = files[source]
      return true
    end)
    stub(FS, "get_current_buffer_dir", function()
      return "/work/api"
    end)
    stub(FS, "get_temp_file", new_temp)
    stub(FS, "get_binary_temp_file", new_temp)
    stub(FS, "open_handle", handle_for)
    stub(FS, "include_file", function(handle, path)
      if files[path] == nil then return nil end
      handle:write(files[path])
      return true
    end)
    stub(FS, "find_file_in_parent_dirs", function()
      return nil
    end)
    stub(FS, "find_files_in_parent_dirs", function(name)
      local found = {}
      local path = "/work/api/" .. name
      if json_files[path] then table.insert(found, path) end
      return found
    end)
    stub(FS, "read_json", function(path)
      return json_files[path]
    end)
    stub(FS, "get_global_scripts_variables", function()
      return nil
    end)
    stub(FS, "get_request_scripts_variables", function()
      return nil
    end)
  end)

  after_each(function()
    for i = #restore_options, 1, -1 do
      CONFIG.options[restore_options[i].key] = restore_options[i].value
    end
    vim.g.kulala_selected_env = nil
    DB.data = nil
    snapshot:revert()
  end)

  local function parse(text, path)
    local requests = DOCUMENT_PARSER.get_document(vim.split(text, "\n"), path or ROOT_FILE)
    return REQUEST_PARSER.parse(requests)
  end

  local function shown_has(text)
    return vim.iter(shown):any(function(message)
      return tostring(message):find(text, 1, true) ~= nil
    end)
  end

  local function tag_value(request, name)
    ---@param m { name: string, value: string }
    local found = vim.iter(request.metadata):find(function(m)
      return m.name == name
    end)
    return found and found.value
  end

  -- @scenario specs/behaviours/http-response-capture.feature: An env-json-key tag stores a JSON response value in a named variable
  it("stores the token field of a JSON response in the token variable", function()
    local request = parse(doc("# @env-json-key token token", "GET https://api.example.com/login"))

    INTERNAL.env_json_key(tag_value(request, "env-json-key"), { body = '{"token": "abc"}' })

    assert.is_same("abc", DB.find_unique("env").token)
  end)

  -- @scenario specs/behaviours/http-response-capture.feature: An env-header-key tag stores a header value and a failed lookup logs an error
  it("stores the X-Session header value in the session variable", function()
    local request = parse(doc("# @env-header-key session X-Session", "GET https://api.example.com/login"))
    files[GLOBALS.HEADERS_FILE] = "HTTP/1.1 200 OK\nX-Session: s-1\n\n"

    INTERNAL.env_header_key(tag_value(request, "env-header-key"))

    assert.is_same("s-1", DB.find_unique("env").session)
  end)

  -- @scenario specs/behaviours/http-response-capture.feature: An env-header-key tag stores a header value and a failed lookup logs an error
  it("logs an error and sets no session variable when the header is missing", function()
    local request = parse(doc("# @env-header-key session X-Session", "GET https://api.example.com/login"))
    files[GLOBALS.HEADERS_FILE] = "HTTP/1.1 200 OK\nContent-Type: text/plain\n\n"

    INTERNAL.env_header_key(tag_value(request, "env-header-key"))

    assert.is_nil(DB.find_unique("env").session)
    assert.is_true(shown_has("Header not found"))
  end)
end)
