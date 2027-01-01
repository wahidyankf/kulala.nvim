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

describe("HTTP authentication and TLS", function()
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

  local function sent_headers(request)
    local headers = {}
    for i, arg in ipairs(request.cmd) do
      if arg == "-H" then table.insert(headers, request.cmd[i + 1]) end
    end
    return headers
  end

  local function arg_after(cmd, flag)
    for i, arg in ipairs(cmd) do
      if arg == flag then return cmd[i + 1] end
    end
  end

  local AUTH_CASES = {
    { scheme = "Basic", header = "Basic user:secret", flag = "--basic" },
    { scheme = "Digest", header = "Digest user:secret", flag = "--digest" },
    { scheme = "NTLM", header = "NTLM user:secret", flag = "--ntlm" },
    { scheme = "Negotiate", header = "Negotiate user:secret", flag = "--negotiate" },
    { scheme = "AWS", header = "AWS user secret region:eu-west-1", flag = "--aws-sigv4" },
  }

  for _, case in ipairs(AUTH_CASES) do
    -- @scenario specs/behaviours/http-auth-and-tls.feature: Basic, Digest, NTLM, Negotiate and AWS auth are sent as curl auth flags
    it("sends " .. case.scheme .. " auth as a curl auth flag", function()
      local request = parse(doc("GET https://api.example.com/private", "Authorization: " .. case.header))

      assert.is_true(vim.tbl_contains(request.cmd, case.flag))
      assert.is_same("user:secret", arg_after(request.cmd, "-u"))
      ---@param h string
      assert.is_nil(vim.iter(sent_headers(request)):find(function(h)
        return h:find("^Authorization:")
      end))
    end)
  end

  -- @scenario specs/behaviours/http-auth-and-tls.feature: verifyHostCertificate false lets a request reach a host with an untrusted certificate
  it("adds --insecure when the selected environment sets verifyHostCertificate to false", function()
    set_env_file { dev = { SSLConfiguration = { verifyHostCertificate = false } } }

    local request = parse(doc("GET https://api.example.com/private"))

    assert.is_true(vim.tbl_contains(request.cmd, "--insecure"))
  end)

  -- @scenario specs/behaviours/http-auth-and-tls.feature: Configured certificates are presented only to their own host
  it("presents the configured client certificate to its own host only", function()
    set_option("certificates", {
      ["api.example.com"] = { cert = "/certs/client.pem", key = "/certs/client.key", cacert = "/certs/ca.pem" },
    })

    local own = parse(doc("GET https://api.example.com/private"))
    local other = parse(doc("GET https://other.example.com/private"))

    assert.is_same("/certs/client.pem", arg_after(own.cmd, "--cert"))
    assert.is_same("/certs/client.key", arg_after(own.cmd, "--key"))
    assert.is_same("/certs/ca.pem", arg_after(own.cmd, "--cacert"))
    assert.is_nil(arg_after(other.cmd, "--cert"))
    assert.is_nil(arg_after(other.cmd, "--key"))
    assert.is_nil(arg_after(other.cmd, "--cacert"))
  end)
end)
