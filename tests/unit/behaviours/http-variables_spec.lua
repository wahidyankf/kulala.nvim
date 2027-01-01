-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT_PARSER = require("kulala.parser.document")
local FS = require("kulala.utils.fs")
local REQUEST_PARSER = require("kulala.parser.request")

-- Hermetic: the file system is an in-memory table behind the fs.lua wrappers, the environment is empty except for the
-- http-client.env.json table a test sets, and the messages the user sees are captured from vim.print. The real parser,
-- request, document and response code run unchanged.
local ROOT_FILE = "/work/api/req.http"
local ENV_FILE = "/work/api/http-client.env.json"

local function doc(...)
  return table.concat({ ... }, "\n")
end

describe("HTTP variables", function()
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
  local function set_option(key, value)
    table.insert(restore_options, { key = key, value = CONFIG.options[key] })
    CONFIG.options[key] = value
  end

  -- Sets the http-client.env.json content that the real environment parser reads for this test.
  local function set_env_file(envs)
    json_files[ENV_FILE] = envs
  end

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
    return (assert(REQUEST_PARSER.parse(requests)))
  end

  local function body_file(request)
    return request.body_temp_file ~= "" and files[request.body_temp_file] or nil
  end

  local function shown_has(text)
    return vim.iter(shown):any(function(message)
      return tostring(message):find(text, 1, true) ~= nil
    end)
  end

  for _, name in ipairs { "base_url", "api-key", "retry2" } do
    -- @scenario specs/behaviours/http-variables.feature: An @name=value line sets a variable usable in later references
    it("sets " .. name .. " from an @name=value line and expands it later", function()
      local request = parse(
        doc(
          "@" .. name .. "=sample",
          "POST https://api.example.com/echo",
          "Content-Type: text/plain",
          "",
          "{{" .. name .. "}}"
        )
      )

      assert.is_same("sample", body_file(request))
    end)
  end

  -- @scenario specs/behaviours/http-variables.feature: A variable value may refer to another variable and expands fully
  it("expands a variable value that refers to another variable", function()
    local request = parse(
      doc(
        "@first={{second}}",
        "@second=done",
        "POST https://api.example.com/echo",
        "Content-Type: text/plain",
        "",
        "{{first}}"
      )
    )

    assert.is_same("done", body_file(request))
  end)

  -- @scenario specs/behaviours/http-variables.feature: A nested environment value is read with dotted names
  it("reads a nested environment value with a dotted name", function()
    set_env_file { dev = { a = { b = { c = "deep" } } } }

    local request = parse(doc("POST https://api.example.com/echo", "Content-Type: text/plain", "", "{{a.b.c}}"))

    assert.is_same("deep", body_file(request))
  end)

  -- @scenario specs/behaviours/http-variables.feature: An unknown variable is sent unchanged and an info note is logged
  it("sends an unknown variable unchanged and logs an info note", function()
    local request = parse(doc("POST https://api.example.com/echo", "Content-Type: text/plain", "", "{{missingName}}"))

    assert.is_same("{{missingName}}", body_file(request))
    assert.is_true(shown_has("was not found"))
  end)

  -- @scenario specs/behaviours/http-variables.feature: An environment value wins over a file variable of the same name
  it("uses the environment value of a name that the file also sets", function()
    set_env_file { dev = { host = "https://prod.example.com" } }

    local request = parse(doc("@host=https://local.example.com", "GET {{host}}/status"))

    assert.is_same("https://prod.example.com/status", request.cmd[#request.cmd])
  end)

  -- @scenario specs/behaviours/http-variables.feature: A variables_scope of request keeps variables to their own request
  it("keeps a variable of one request out of the next request", function()
    set_option("variables_scope", "request")

    local requests = DOCUMENT_PARSER.get_document(
      vim.split(
        doc(
          "@token=abc",
          "POST https://api.example.com/a",
          "###",
          "POST https://api.example.com/b",
          "Content-Type: text/plain",
          "",
          "{{token}}"
        ),
        "\n"
      ),
      ROOT_FILE
    )
    assert(requests)
    assert.is_same("abc", requests[1].variables.token)

    local second = REQUEST_PARSER.parse(requests, requests[2])

    assert.is_same("{{token}}", body_file(second))
  end)
end)
