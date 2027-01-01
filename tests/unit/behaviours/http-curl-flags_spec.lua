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

local function doc(...)
  return table.concat({ ... }, "\n")
end

describe("HTTP curl flags", function()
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

  local function shown_has(text)
    return vim.iter(shown):any(function(message)
      return tostring(message):find(text, 1, true) ~= nil
    end)
  end

  local function arg_after(cmd, flag)
    for i, arg in ipairs(cmd) do
      if arg == flag then return cmd[i + 1] end
    end
  end

  -- @scenario specs/behaviours/http-curl-flags.feature: Additional curl options are added to every request
  it("adds the additional curl options to every request", function()
    set_option("additional_curl_options", { "--compressed" })

    local first = parse(doc("GET https://api.example.com/one"))
    local second = parse(doc("GET https://api.example.com/two"))

    assert.is_true(vim.tbl_contains(first.cmd, "--compressed"))
    assert.is_true(vim.tbl_contains(second.cmd, "--compressed"))
  end)

  -- @scenario specs/behaviours/http-curl-flags.feature: A curl tag adds its flag to the request
  it("passes the body to curl with --data-urlencode", function()
    local request = parse(
      doc(
        "# @curl-data-urlencode",
        "POST https://api.example.com/form",
        "Content-Type: application/x-www-form-urlencoded",
        "",
        "text=a b"
      )
    )

    assert.is_same("text=a b", arg_after(request.cmd, "--data-urlencode"))
  end)

  for _, flag in ipairs { "curl-global-insecure", "grpc-global-plaintext" } do
    -- @scenario specs/behaviours/http-curl-flags.feature: Deprecated curl-global and grpc-global flags warn and are ignored
    it("ignores " .. flag .. " and shows a deprecation warning", function()
      local request = parse(doc("# @" .. flag, "GET https://api.example.com/status"))

      assert.is_truthy(request)
      assert.is_false(vim.tbl_contains(request.cmd, "--insecure"))
      assert.is_false(vim.tbl_contains(request.cmd, "--plaintext"))
      assert.is_same("https://api.example.com/status", request.cmd[#request.cmd])
      assert.is_true(shown_has("deprecated"))
    end)
  end

  -- @scenario specs/behaviours/http-curl-flags.feature: An accept chunked tag streams the response as chunks arrive
  it("runs curl in non-buffered mode for an accept chunked request", function()
    local request = parse(doc("# @accept chunked", "GET https://api.example.com/stream"))

    assert.is_true(vim.tbl_contains(request.cmd, "-N"))
    assert.is_false(vim.tbl_contains(request.cmd, "-s"))
  end)
end)
