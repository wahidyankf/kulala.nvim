-- Unit binding for proto-certificates.feature.
-- Hermetic: the request is parsed and run through the real command queue; curl is the doubles' curl, so no process,
-- no network and no certificate file is read. The certificate arguments that reach curl are what the caller hands over.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Kulala = require("kulala")
local UI = require("kulala.ui")

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function result_text()
  local buf = UI.get_kulala_buffer()
  return buf and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") or ""
end

-- Puts the document in a scratch buffer, runs it and returns the curl command it sent (nil if none was sent).
local function send(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. ".http")
  vim.api.nvim_set_current_buf(buf)
  DB.set_current_buffer(buf)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })

  local before = #D.sent
  Kulala.run()
  vim.wait(3000, function()
    return #D.sent > before
  end, 5)
  return D.sent[before + 1]
end

-- True once the result window holds the text: the response is shown to the user.
local function shows(text)
  return vim.wait(3000, function()
    return result_text():find(text, 1, true) ~= nil
  end, 5)
end

describe("Client certificates and certificate verification (unit)", function()
  before_each(function()
    D.install()
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
  end)

  after_each(function()
    pcall(Kulala.close)
    D.reset()
  end)

  local ENTRY_CASES = {
    { entry = "localhost", url = "https://localhost/api" },
    { entry = "www.somewhere.com:8443", url = "https://www.somewhere.com:8443/api" },
    { entry = "*.example.com", url = "https://api.example.com/items" },
  }

  for _, case in ipairs(ENTRY_CASES) do
    -- @scenario specs/behaviours/proto-certificates.feature: Client certificate is chosen by host, host and port, or wildcard
    it("presents the client certificate of the entry " .. case.entry .. " to its host", function()
      CONFIG.options.certificates = { [case.entry] = { cert = "client.crt", key = "client.key" } }

      local cmd = send { "GET " .. case.url }

      assert.is_same("client.crt", arg_after(cmd, "--cert"))
    end)
  end

  -- @scenario specs/behaviours/proto-certificates.feature: The cert file and key file are presented to the server
  it("hands the cert file and the key file of the entry to curl", function()
    CONFIG.options.certificates = {
      localhost = { cert = "/certs/localhost.crt", key = "/certs/localhost.key" },
    }

    local cmd = send { "GET https://localhost/api" }

    assert.is_same("/certs/localhost.crt", arg_after(cmd, "--cert"))
    assert.is_same("/certs/localhost.key", arg_after(cmd, "--key"))
  end)

  -- @scenario specs/behaviours/proto-certificates.feature: Certificate verification is skipped when verifyHostCertificate is false
  it("adds --insecure for an environment that sets verifyHostCertificate to false, and shows the response", function()
    D.files["/ws/http/http-client.env.json"] = vim.json.encode {
      dev = { SSLConfiguration = { verifyHostCertificate = false } },
    }
    vim.g.kulala_selected_env = "dev"
    D.replies["https://localhost:8443/api"] = { headers = "HTTP/1.1 200 OK\n", body = "tls-skipped-ok" }

    local cmd = send { "GET https://localhost:8443/api" }

    assert.is_true(vim.tbl_contains(cmd, "--insecure"))
    assert.is_true(shows("tls-skipped-ok"))
    ---@param m string
    assert.is_false(vim.iter(D.messages):any(function(m)
      return m:lower():find("certificate", 1, true) ~= nil
    end))
  end)

  -- @scenario specs/behaviours/proto-certificates.feature: A CA file and a certificate password from the entry are used
  it("hands the CA file to curl and unlocks the client certificate with the entry password", function()
    CONFIG.options.certificates = {
      ["api.example.com"] = {
        cacert = "/certs/ca.pem",
        cert = "/certs/client.crt",
        key = "/certs/client.key",
        password = "p4ss",
      },
    }

    local cmd = send { "GET https://api.example.com/items" }

    assert.is_same("/certs/ca.pem", arg_after(cmd, "--cacert"))
    assert.is_same("/certs/client.crt:p4ss", arg_after(cmd, "--cert"))
    assert.is_same("/certs/client.key", arg_after(cmd, "--key"))
  end)
end)
