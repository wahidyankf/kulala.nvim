-- Support for the HTTP end-to-end specs. Certificates are made with the real openssl binary, HTTPS reaches the plugin
-- through a real node process (http-tls-proxy.mjs) that hands the decrypted bytes to the recording server of helper.lua,
-- and every file is real. Nothing here stands in for curl, the file system or the plugin.
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local helper = require("e2e.helper")
local kulala = require("kulala")

local M = {}

local EC = { "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes" }

---Returns a new empty scratch folder. helper.finish removes the folder of a .http file; the caller removes this one.
---@return string
function M.scratch()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

---Runs openssl in a folder and fails the test with its error when it does not succeed.
---@param args string[]
---@param cwd string
local function openssl(args, cwd)
  local done = vim.system(vim.list_extend({ "openssl" }, args), { cwd = cwd, text = true }):wait(30000)
  assert(done.code == 0, "openssl failed: " .. (done.stderr or ""))
end

---Makes a self-signed certificate for one host, as a server with no trusted issuer would present.
---@param dir string
---@param host string
---@return { cert: string, key: string }
function M.self_signed(dir, host)
  local cert, key = dir .. "/self.pem", dir .. "/self.key"
  openssl(
    vim.list_extend(
      { "req", "-x509" },
      vim.list_extend(vim.deepcopy(EC), {
        "-keyout",
        key,
        "-out",
        cert,
        "-days",
        "1",
        "-subj",
        "/CN=" .. host,
        "-addext",
        "subjectAltName=DNS:" .. host,
      })
    ),
    dir
  )
  return { cert = cert, key = key }
end

---Makes a certificate authority, then a server certificate for the host names it is given, signed by that authority.
---@param dir string
---@param names string[] host names the certificate covers
---@return { ca: string, cert: string, key: string }
function M.signed_server(dir, names)
  local ca, ca_key = dir .. "/ca.pem", dir .. "/ca.key"
  openssl(
    vim.list_extend(
      { "req", "-x509" },
      vim.list_extend(vim.deepcopy(EC), {
        "-keyout",
        ca_key,
        "-out",
        ca,
        "-days",
        "1",
        "-subj",
        "/CN=kulala-e2e-ca",
      })
    ),
    dir
  )

  local key, csr = dir .. "/server.key", dir .. "/server.csr"
  openssl(
    vim.list_extend(
      { "req" },
      vim.list_extend(vim.deepcopy(EC), { "-keyout", key, "-out", csr, "-subj", "/CN=" .. names[1] })
    ),
    dir
  )

  local ext = dir .. "/server.ext"
  local sans = vim.tbl_map(function(name)
    return "DNS:" .. name
  end, names)
  vim.fn.writefile({ "subjectAltName=" .. table.concat(sans, ",") }, ext)

  local cert = dir .. "/server.pem"
  openssl({
    "x509",
    "-req",
    "-in",
    csr,
    "-CA",
    ca,
    "-CAkey",
    ca_key,
    "-CAcreateserial",
    "-out",
    cert,
    "-days",
    "1",
    "-extfile",
    ext,
  }, dir)
  return { ca = ca, cert = cert, key = key }
end

---Makes a client certificate and key, for a test that checks what curl presents.
---@param dir string
---@return { cert: string, key: string }
function M.client_cert(dir)
  local cert, key = dir .. "/client.pem", dir .. "/client.key"
  openssl(
    vim.list_extend(
      { "req", "-x509" },
      vim.list_extend(vim.deepcopy(EC), {
        "-keyout",
        key,
        "-out",
        cert,
        "-days",
        "1",
        "-subj",
        "/CN=kulala-e2e-client",
      })
    ),
    dir
  )
  return { cert = cert, key = key }
end

---Starts a recording server behind a TLS terminator for the host names. The plugin trusts the certificate through its
---own certificate setting, so the requests need no insecure option. The fixture's stop removes the certificate folder.
---@param routes table the routes of helper.start_server
---@param hosts string[] the host names the requests use, such as api.example.com
---@return { server: table, opts: table, stop: fun() }
function M.https_fixture(routes, hosts)
  local server = helper.start_server(routes)
  local pki_dir = M.scratch()
  local pki = M.signed_server(pki_dir, hosts)
  local tls = M.start_tls(server.port, pki)
  local certificates = {}
  for _, host in ipairs(hosts) do
    certificates[host .. ":443"] = { cacert = pki.ca }
  end
  return {
    server = server,
    opts = { certificates = certificates, additional_curl_options = M.connect_to(hosts, tls.port) },
    stop = function()
      tls.stop()
      server.stop()
      vim.fn.delete(pki_dir, "rf")
    end,
  }
end

---Starts the TLS terminator in front of a recording server. Its connections lists what each client asked for.
---@param backend_port integer the port of the plain HTTP server from helper.start_server
---@param pki { cert: string, key: string }
---@param client_ca? string a file name that turns on the client certificate request
---@param protocol? string "h2" to offer HTTP/2 to the client; by default the terminator copies the bytes as they are
---@return { port: integer, connections: table, versions: string[], stop: fun() }
function M.start_tls(backend_port, pki, client_ca, protocol)
  assert(protocol == nil or protocol == "h2", "unknown TLS terminator protocol: " .. tostring(protocol))
  local script = debug.getinfo(1, "S").source:sub(2):gsub("[^/]*$", "") .. "http-tls-proxy.mjs"
  local args = { helper.node_binary(), script, pki.cert, pki.key, tostring(backend_port) }
  if client_ca or protocol then table.insert(args, client_ca or "-") end
  if protocol then table.insert(args, protocol) end

  local handle = { port = nil, connections = {}, versions = {} }
  local buffered = ""
  local proxy = helper.track(vim.system(args, {
    text = true,
    stdout = function(_, data)
      if not data then return end
      buffered = buffered .. data
      while true do
        local line, rest = buffered:match("^([^\n]*)\n(.*)$")
        if not line then break end
        buffered = rest
        local version = line:match("^http (%S+)$")
        if not handle.port then
          handle.port = tonumber(line)
        elseif version then
          table.insert(handle.versions, version)
        else
          local sni, client = line:match("^conn (%S+) (%S+)$")
          if sni then table.insert(handle.connections, { sni = sni, client = client }) end
        end
      end
    end,
  }))

  local listening, err = pcall(helper.wait_for, "the TLS terminator to listen", function()
    return handle.port ~= nil
  end)
  if not listening then
    helper.stop_child(proxy)
    error(err, 0)
  end

  function handle.stop()
    helper.stop_child(proxy)
  end

  return handle
end

---The curl options that send each host name to the TLS terminator on loopback, so the URLs keep their host names.
---@param hosts string[]
---@param port integer
---@return string[]
function M.connect_to(hosts, port)
  local options = {}
  for _, host in ipairs(hosts) do
    vim.list_extend(options, { "--connect-to", ("%s:443:127.0.0.1:%d"):format(host, port) })
  end
  return options
end

---Makes sure no cookie jar from an earlier test is left, and returns the jar path.
---@return string
function M.reset_cookie_jar()
  vim.fn.delete(GLOBALS.COOKIES_JAR_FILE)
  return GLOBALS.COOKIES_JAR_FILE
end

---Returns the lines of the cookie jar, or an empty list when curl wrote none.
---@return string[]
function M.cookie_jar_lines()
  if vim.fn.filereadable(GLOBALS.COOKIES_JAR_FILE) == 0 then return {} end
  return vim.fn.readfile(GLOBALS.COOKIES_JAR_FILE)
end

---Writes lines to a named file in a folder and edits it, as a user would. It returns the folder.
---@param lines string[]
---@param name string
---@param folder? string the folder to write in; a new scratch folder by default
---@return string
function M.open_named(lines, name, folder)
  local dir = folder or M.scratch()
  local path = dir .. "/" .. name
  vim.fn.writefile(lines, path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  return dir
end

---Opens lines as a request.http file, sends the first request with the plugin and waits for its response. It returns the
---plugin's notices and the result text, and the folder, which the caller passes to helper.finish. The file goes in a new
---scratch folder unless the caller names one that already holds the files the request needs.
---@param lines string[]
---@param opts? table options for the plugin's setup
---@param folder? string
---@return { notices: table[], result: string, dir: string, settled: boolean }
function M.run_file(lines, opts, folder)
  helper.fresh_state(opts or {})
  local dir = M.open_named(lines, "request.http", folder)
  local before = #DB.global_data.responses
  local notices = helper.record_log()
  kulala.run()
  local settled = pcall(helper.wait_for_response, before)
  helper.restore_log()
  local shown = vim.fn.bufnr(require("kulala.globals").UI_ID) > 0
  return { notices = notices, result = shown and helper.result_text() or "", dir = dir, settled = settled }
end

---Returns the notices of a run as "LEVEL message" strings, so an assertion reads plainly.
---@param notices table[]
---@return string[]
function M.messages(notices)
  return vim.tbl_map(function(notice)
    return notice.message
  end, notices)
end

---Returns the text of a file, or nil when it does not exist.
---@param path string
---@return string|nil
function M.read(path)
  if vim.fn.filereadable(path) == 0 then return nil end
  return table.concat(vim.fn.readfile(path), "\n")
end

return M
