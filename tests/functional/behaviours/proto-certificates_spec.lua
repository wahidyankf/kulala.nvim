local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Kulala = require("kulala")

local h = require("test_helper")

-- Real files and real buffers: each .http file and the http-client.env.json file are written to a temp folder and
-- opened, so the certificate settings and the environment are read from disk as a user's files are. The curl command
-- is the stubbed one: curl never starts, and the command it would run is recorded. No network and no certificate file
-- is read.

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function text_of(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

-- The text of the result window, or "" when it is not open.
local function result_text()
  local buf = h.get_kulala_buf()
  return buf > 0 and text_of(buf) or ""
end

describe("Client certificates and certificate verification (integration)", function()
  local dir, curl, system, output, sent, saved_options

  local function open_http(name, lines)
    local path = dir .. "/" .. name
    vim.fn.writefile(lines, path)
    vim.cmd.edit(path)
    return path
  end

  -- Sends the request in the current buffer and returns the curl command that the run started.
  local function run_current()
    local before = #sent
    Kulala.run()
    vim.wait(3000, function()
      return #sent > before
    end, 5)
    return sent[before + 1]
  end

  local function shows(text)
    return vim.wait(3000, function()
      return result_text():find(text, 1, true) ~= nil
    end, 5)
  end

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    sent = {}
    curl = h.Curl.stub { ["*"] = { stats = '{"response_code": 200}' } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        table.insert(sent, sys.args.cmd)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    CONFIG.setup {
      default_view = "body",
      display_mode = "split",
      debug = true,
      global_keymaps = true,
      global_keymaps_prefix = "",
    }
    DB.global_data.responses = {}
    DB.global_data.replay = nil
    dir = vim.fn.tempname() .. "-proto-authorization"
    vim.fn.mkdir(dir, "p")
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.g.kulala_selected_env = nil
    DB.data = nil
    vim.fn.delete(dir, "rf")
  end)

  local ENTRY_CASES = {
    { entry = "localhost", url = "https://localhost/api" },
    { entry = "www.somewhere.com:8443", url = "https://www.somewhere.com:8443/api" },
    { entry = "*.example.com", url = "https://api.example.com/items" },
  }

  for index, case in ipairs(ENTRY_CASES) do
    -- @scenario specs/behaviours/proto-certificates.feature: Client certificate is chosen by host, host and port, or wildcard
    it("presents the client certificate of the entry " .. case.entry .. " from a real file", function()
      CONFIG.options.certificates = { [case.entry] = { cert = "client.crt", key = "client.key" } }
      open_http("entry-" .. index .. ".http", { "GET " .. case.url })

      local cmd = run_current()

      assert.is_same("client.crt", arg_after(cmd, "--cert"))
    end)
  end

  -- @scenario specs/behaviours/proto-certificates.feature: The cert file and key file are presented to the server
  it("hands the cert file and the key file of the entry to curl", function()
    CONFIG.options.certificates = {
      localhost = { cert = "/certs/localhost.crt", key = "/certs/localhost.key" },
    }
    open_http("cert-key.http", { "GET https://localhost/api" })

    local cmd = run_current()

    assert.is_same("/certs/localhost.crt", arg_after(cmd, "--cert"))
    assert.is_same("/certs/localhost.key", arg_after(cmd, "--key"))
  end)

  -- @scenario specs/behaviours/proto-certificates.feature: Certificate verification is skipped when verifyHostCertificate is false
  it(
    "skips verification for the environment that sets verifyHostCertificate to false, and shows the response",
    function()
      h.Curl.stub { ["https://localhost:8443/api"] = { headers = "HTTP/1.1 200 OK\n", body = "tls-skipped-ok" } }
      vim.fn.writefile(
        { "{", '  "dev": { "SSLConfiguration": { "verifyHostCertificate": false } }', "}" },
        dir .. "/http-client.env.json"
      )
      vim.g.kulala_selected_env = "dev"
      open_http("insecure.http", { "GET https://localhost:8443/api" })

      local cmd = run_current()

      assert.is_true(vim.tbl_contains(cmd, "--insecure"))
      assert.is_true(shows("tls-skipped-ok"))
      ---@param line string
      assert.is_false(vim.iter(output.log):any(function(line)
        return line:lower():find("certificate", 1, true) ~= nil
      end))
    end
  )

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
    open_http("ca-password.http", { "GET https://api.example.com/items" })

    local cmd = run_current()

    assert.is_same("/certs/ca.pem", arg_after(cmd, "--cacert"))
    assert.is_same("/certs/client.crt:p4ss", arg_after(cmd, "--cert"))
    assert.is_same("/certs/client.key", arg_after(cmd, "--key"))
  end)
end)
