-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local h = require("test_helper")
local parser = require("kulala.parser.request")

-- Real files and a real buffer: each .http file is written to a temp folder and opened, so relative paths, body temp
-- files and the environment file are read from disk as they are for a user. No network: curl is never started.

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

describe("HTTP authentication and TLS (integration)", function()
  local dir, restore

  local function open_http(name, lines)
    local path = dir .. "/" .. name
    vim.fn.writefile(lines, path)
    vim.cmd.edit(path)
    return path
  end

  local function set_option(key, value)
    table.insert(restore, { key = key, value = CONFIG.options[key] })
    CONFIG.options[key] = value
  end

  before_each(function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    restore = {}
    DB.data = nil
  end)

  after_each(function()
    for i = #restore, 1, -1 do
      CONFIG.options[restore[i].key] = restore[i].value
    end
    vim.g.kulala_selected_env = nil
    DB.data = nil
    h.delete_all_bufs()
    vim.fn.delete(dir, "rf")
  end)

  local shown, snapshot

  before_each(function()
    snapshot = assert:snapshot()
    shown = {}
    stub(vim, "print", function(message)
      table.insert(shown, message)
    end)
  end)

  after_each(function()
    snapshot:revert()
  end)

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
      open_http("req.http", { "GET https://api.example.com/private", "Authorization: " .. case.header })

      local request = assert(parser.parse())

      assert.is_true(vim.tbl_contains(request.cmd, case.flag))
      assert.is_same("user:secret", arg_after(request.cmd, "-u"))
    end)
  end

  -- @scenario specs/behaviours/http-auth-and-tls.feature: Configured certificates are presented only to their own host
  it("presents the configured client certificate to its own host only", function()
    set_option("certificates", {
      ["api.example.com"] = { cert = "/certs/client.pem", key = "/certs/client.key", cacert = "/certs/ca.pem" },
    })

    open_http("own.http", { "GET https://api.example.com/private" })
    local own = assert(parser.parse())
    open_http("other.http", { "GET https://other.example.com/private" })
    local other = assert(parser.parse())

    assert.is_same("/certs/client.pem", arg_after(own.cmd, "--cert"))
    assert.is_same("/certs/ca.pem", arg_after(own.cmd, "--cacert"))
    assert.is_nil(arg_after(other.cmd, "--cert"))
    assert.is_nil(arg_after(other.cmd, "--cacert"))
  end)
end)
