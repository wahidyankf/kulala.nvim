-- Shared helpers for the end-to-end specs of the proto-*.feature files. Each spec drives the plugin through its public API
-- in a real Neovim, with the real curl, openssl and node processes and loopback servers from e2e.helper. Nothing here
-- mocks a process, a file or the network. A browser or xdg-open named in a test is a small program the test writes, so
-- the plugin starts a real process and the test reads what that process received.
local CMD = require("kulala.cmd")
local DB = require("kulala.db")
local helper = require("e2e.helper")
local replace = require("test_helper.replace").replace
local percent_decode = require("kulala.utils.uri").decode

local M = {}

local HOST = "127.0.0.1"
local E2E_DIR = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")

-- A long run of tests can trim the message history, so a byte offset would go stale. A mark is a unique message instead.

---Everything the plugin has printed. The Logger writes through vim.print, which lands in :messages.
---@return string
function M.messages()
  return vim.api.nvim_exec2("messages", { output = true }).output
end

---Prints a unique marker into the messages, so a test can read only what comes after it.
---@return integer the mark
function M.mark()
  -- The counter lives in vim.g, which survives the per-file reload of this module, so every mark is unique.
  local n = (vim.g.kulala_e2e_mark or 0) + 1
  vim.g.kulala_e2e_mark = n
  vim.api.nvim_echo({ { "kulala-e2e-mark-" .. n .. "/" } }, true, {})
  return n
end

---@param mark integer
---@return string the messages printed after the mark
function M.since(mark)
  local text = M.messages()
  local _, finish = text:find("kulala-e2e-mark-" .. mark .. "/", 1, true)
  assert(finish, "mark " .. mark .. " is no longer in the messages")
  return text:sub(finish + 1)
end

---@return string a new empty folder under TMPDIR
function M.new_dir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

---@param path string
---@param text string
---@return string
function M.write(path, text)
  local fh = assert(io.open(path, "w"))
  fh:write(text)
  fh:close()
  return path
end

---@param path string
---@return string|nil
function M.read(path)
  local fh = io.open(path, "r")
  if not fh then return nil end
  local text = fh:read("*a")
  fh:close()
  return text
end

---@param path string
---@param value table
function M.write_json(path, value)
  return M.write(path, vim.json.encode(value))
end

---@param path string
---@return table|nil
function M.read_json(path)
  local text = M.read(path)
  return text and vim.json.decode(text)
end

---Writes an executable shell script. The plugin starts it as its browser or as a system opener.
---@param path string
---@param body string shell lines, after the shebang
---@return string
function M.write_script(path, body)
  M.write(path, "#!/bin/sh\n" .. body .. "\n")
  vim.fn.setfperm(path, "rwxr-xr-x")
  return path
end

---Runs the real openssl binary. A failure stops the test with its message.
---@param args string[]
---@param stdin? string
---@return string stdout raw bytes
function M.openssl(args, stdin)
  local done = vim.system({ "openssl", unpack(args) }, { stdin = stdin }):wait(30000)
  assert(done.code == 0, "openssl " .. table.concat(args, " ") .. " failed: " .. (done.stderr or ""))
  return done.stdout
end

---@param text string
---@return string the SHA-256 digest of the text, computed by openssl
function M.sha256(text)
  return M.openssl({ "dgst", "-sha256", "-binary" }, text)
end

---@param key string
---@param text string
---@return string the HMAC-SHA256 of the text, computed by openssl with the key passed as an argument
function M.hmac_sha256(key, text)
  return M.openssl({ "dgst", "-sha256", "-hmac", key, "-binary" }, text)
end

---@param text string
---@return string Base64url without padding, the encoding JWT and PKCE use
function M.base64url(text)
  return (vim.base64.encode(text):gsub("+", "-"):gsub("/", "_"):gsub("=+$", ""))
end

---@param text string
---@return string the MD5 hex digest of the text, computed by openssl
function M.md5_hex(text)
  return M.openssl({ "dgst", "-md5", "-r" }, text):match("^(%x+)")
end

---@return integer a port that nothing listens on now
function M.free_port()
  -- Ports from 20000 to 32000 are below the range that outgoing connections take their own ports from (32768 and up on
  -- Linux), so a client cannot take the port between this check and the plugin's listen.
  for attempt = 0, 999 do
    local port = 20000 + (math.floor(vim.uv.hrtime() / 1000) + attempt) % 12001
    local probe = assert(vim.uv.new_tcp())
    local bound = probe:bind(HOST, port)
    probe:close()
    if bound then return port end
  end
  error("no free loopback port between 20000 and 32000")
end

---Holds a port with a real listening socket, so a plugin that binds it fails.
---@return table with port and stop()
function M.occupy_port()
  local server = assert(vim.uv.new_tcp())
  assert(server:bind(HOST, 0))
  assert(server:listen(8, function() end))
  local port = assert(server:getsockname()).port
  return {
    port = port,
    stop = function()
      if not server:is_closing() then server:close() end
    end,
  }
end

---Starts a loopback HTTP server, through the helper server. Each route is a table, as in e2e.helper, or a function that
---gets the request being answered and returns its route. The server records every request it receives.
---@param handlers table<string, table|fun(request: table): table>
---@return table the server from e2e.helper.start_server
function M.provider(handlers)
  local server
  local routes = setmetatable({}, {
    __index = function(_, key)
      local handler = handlers[key]
      if type(handler) == "function" then return handler(server.requests[#server.requests]) end
      return handler
    end,
  })
  server = helper.start_server(routes)
  return server
end

---Reads an application/x-www-form-urlencoded body.
---@param body string|nil
---@return table<string, string>
function M.form(body)
  local out = {}
  for pair in (body or ""):gmatch("[^&]+") do
    local key, value = pair:match("^([^=]*)=?(.*)$")
    out[percent_decode(key)] = percent_decode(value)
  end
  return out
end

---Starts a node process, the TLS terminator of e2e/mtls-proxy.mjs or e2e/tls-proxy.mjs, and waits for its port.
---@param args string[] the arguments after the script
---@param script? string the file name in this folder, default mtls-proxy.mjs
---@return table with port and stop()
function M.start_node_proxy(args, script)
  local port
  local command = { helper.node_binary(), E2E_DIR .. "/" .. (script or "mtls-proxy.mjs") }
  vim.list_extend(command, args)
  local proxy = helper.track(vim.system(command, {
    stdout = function(_, data)
      if data and not port then port = tonumber(data:match("%d+")) end
    end,
  }))
  local listening, err = pcall(helper.wait_for, "the TLS proxy to listen", function()
    return port ~= nil
  end)
  if not listening then
    helper.stop_child(proxy)
    error(err, 0)
  end
  return {
    port = port,
    stop = function()
      helper.stop_child(proxy)
    end,
  }
end

---Starts a loopback HTTP server that keeps each connection open, as NTLM needs: curl sends the three messages of the
---handshake on one connection. The handler gets each request and returns { status, headers?, body? }.
---@param handler fun(request: table): table
---@return table with port, requests (every request received, in order), url(path) and stop()
function M.keepalive_server(handler)
  local server = assert(vim.uv.new_tcp())
  assert(server:bind(HOST, 0))
  local port = assert(server:getsockname()).port
  local requests, clients = {}, {}

  assert(server:listen(16, function(err)
    assert(not err, err)
    local client = assert(vim.uv.new_tcp())
    clients[client] = true
    server:accept(client)
    local raw = ""
    client:read_start(function(read_err, chunk)
      if read_err or not chunk then
        clients[client] = nil
        if not client:is_closing() then client:close() end
        return
      end
      raw = raw .. chunk
      while true do
        local head_end = raw:find("\r\n\r\n", 1, true)
        if not head_end then break end
        local method, target
        local headers = {}
        local first = true
        for line in raw:sub(1, head_end - 1):gmatch("[^\r\n]+") do
          if first then
            method, target = line:match("^(%S+)%s+(%S+)")
            first = false
          else
            local name, value = line:match("^([^:]+):%s*(.-)%s*$")
            if name then headers[name:lower()] = value end
          end
        end
        local length = tonumber(headers["content-length"] or "0") or 0
        local body_end = head_end + 3 + length
        if #raw < body_end then break end

        local request = {
          method = method,
          target = target,
          path = target and target:match("^[^?]*"),
          headers = headers,
          body = raw:sub(head_end + 4, body_end),
        }
        raw = raw:sub(body_end + 1)
        requests[#requests + 1] = request

        local route = handler(request)
        local body = route.body or ""
        local reply = { "HTTP/1.1 " .. route.status .. " " .. (route.status == 401 and "Unauthorized" or "OK") }
        local out_headers = vim.tbl_extend("force", { ["Content-Length"] = tostring(#body) }, route.headers or {})
        for name, value in pairs(out_headers) do
          table.insert(reply, name .. ": " .. value)
        end
        client:write(table.concat(reply, "\r\n") .. "\r\n\r\n" .. body)
      end
    end)
  end))

  return {
    port = port,
    requests = requests,
    url = function(path)
      return ("http://%s:%d%s"):format(HOST, port, path)
    end,
    stop = function()
      for client in pairs(clients) do
        if not client:is_closing() then client:close() end
      end
      if not server:is_closing() then server:close() end
    end,
  }
end

---Reads the JSON lines that the mTLS proxy wrote, one per connection it accepted.
---@param path string
---@return table[]
function M.read_records(path)
  local out = {}
  for line in (M.read(path) or ""):gmatch("[^\n]+") do
    table.insert(out, vim.json.decode(line))
  end
  return out
end

---Writes the environment files a request reads: the public one with the Security.Auth entry and the private one with the
---saved token data. Both sit in the folder of the request file, where the plugin looks for them.
---@param dir string
---@param env table|nil keys: config (the auth entry), auth_data (the saved data), dev (extra values for the dev env)
function M.write_env(dir, env)
  env = env or {}
  local dev = vim.tbl_deep_extend("force", { Security = { Auth = { ["auth-id"] = env.config or {} } } }, env.dev or {})
  M.write_json(dir .. "/http-client.env.json", { dev = dev })
  if env.auth_data then
    M.write_json(dir .. "/http-client.private.env.json", {
      dev = { Security = { Auth = { ["auth-id"] = { auth_data = env.auth_data } } } },
    })
  end
end

---Opens a request file with its environment files in the same folder, as a user would open it.
---@param lines string[]
---@param env? table see M.write_env
---@return string the folder, which helper.finish removes
function M.open_request(lines, env)
  local dir = helper.open_http_file(lines)
  if env then M.write_env(dir, env) end
  return dir
end

---Sends the request in the current buffer, waits for the response and returns it.
---@return table the response from DB.global_data
function M.run_current()
  local before = #DB.global_data.responses
  require("kulala").run()
  helper.wait_for_response(before)
  return DB.global_data.responses[#DB.global_data.responses]
end

---Waits until the plugin has settled, with a message printed after the mark.
---@param text string
---@param mark integer
---@param timeout_ms? integer
function M.wait_message(text, mark, timeout_ms)
  helper.wait_for("the message: " .. text, function()
    return M.since(mark):find(text, 1, true) ~= nil
  end, timeout_ms)
end

local original_print, original_write
---Records the lines the plugin prints: vim.print, and io.write, which Logger uses inside a fast event (a libuv timer
---or a process exit), where vim.print is not allowed. Lines written that way never reach :messages, so a test that
---waits for one reads this record. The original functions still run.
---@return string[] the lines, filled as the run goes
function M.record_output()
  M.restore_prints()
  local printed = {}
  original_print, original_write = vim.print, io.write
  replace(vim, "print", function(...)
    local parts = {}
    for i = 1, select("#", ...) do
      parts[#parts + 1] = tostring((select(i, ...)))
    end
    printed[#printed + 1] = table.concat(parts, " ")
    return original_print(...)
  end)
  replace(io, "write", function(...)
    local parts = {}
    for i = 1, select("#", ...) do
      parts[#parts + 1] = tostring((select(i, ...)))
    end
    printed[#printed + 1] = table.concat(parts, "")
    return original_write(...)
  end)
  return printed
end

---Puts back the functions that M.record_output replaced, if it replaced them.
function M.restore_prints()
  if original_print then
    vim.print, io.write = original_print, original_write
    original_print, original_write = nil, nil
  end
end

---Waits until the run queue is idle.
function M.wait_settled(timeout_ms)
  helper.wait_for("the run to settle", function()
    return CMD.queue.status ~= "running"
  end, timeout_ms)
end

---Writes a browser the plugin starts as its Browser CMD. It records its arguments, one per line, into args.txt, then runs
---the shell steps given. Steps may call curl, so the redirect reaches the plugin's listener the way a real browser does.
---@param dir string
---@param steps? string[]
---@return string script, string args_path
function M.browser(dir, steps)
  local args_path = dir .. "/browser-args.txt"
  local body = "printf '%s\\n' \"$@\" > '" .. args_path .. "'\n" .. table.concat(steps or {}, "\n")
  return M.write_script(dir .. "/browser.sh", body), args_path
end

---Writes an xdg-open in a folder of its own. The pinned runtime installs no opener, but the hosted Ubuntu image can
---ship an xdg-open. A test that needs a known opener puts this recording program first on PATH, and the plugin's
---vim.ui.open then runs it for a device code or a default browser.
---@param dir string
---@return string bin the folder to put first on PATH
---@return string args_path the path of the recorded arguments
function M.system_opener(dir)
  local bin = dir .. "/bin"
  vim.fn.mkdir(bin, "p")
  local args_path = dir .. "/opener-args.txt"
  M.write_script(bin .. "/xdg-open", "printf '%s\\n' \"$@\" > '" .. args_path .. "'")
  return bin, args_path
end

---Puts a folder first on PATH for the rest of the test; the returned function restores it.
---@param folder string
---@return fun() restore
function M.prepend_path(folder)
  local old = vim.env.PATH
  vim.env.PATH = folder .. ":" .. old
  return function()
    vim.env.PATH = old
  end
end

---Replaces PATH for the rest of the test with a new folder that holds symlinks to the named tools only. Each tool is
---resolved on the PATH as it is when this is called, so the test names what it needs and nothing else on the host is
---found. The returned function restores the old PATH.
---@param tools string[] the names of the tools to keep, such as "curl"
---@return fun() restore
function M.isolate_path(tools)
  local bin = M.new_dir()
  for _, tool in ipairs(tools) do
    local found = vim.fn.exepath(tool)
    assert(found ~= "", "isolate_path: " .. tool .. " is not installed, so the test cannot keep it on PATH")
    assert(vim.uv.fs_symlink(found, bin .. "/" .. tool))
  end
  local old = vim.env.PATH
  vim.env.PATH = bin
  return function()
    vim.env.PATH = old
  end
end

---Waits until the plugin has saved an access token into the private env file of a folder.
---@param dir string the folder of the request file
function M.wait_saved_token(dir)
  local path = dir .. "/http-client.private.env.json"
  helper.wait_for("the access token to be saved", function()
    return vim.fn.filereadable(path) == 1 and M.read(path):find('"access_token"', 1, true) ~= nil
  end, 10000)
end

---@param server table a server from M.provider or e2e.helper
---@param method string
---@param path string
---@return table|nil the last request with that method and path
function M.find_request(server, method, path)
  for i = #server.requests, 1, -1 do
    local request = server.requests[i]
    if request.method == method and request.path == path then return request end
  end
end

---A JSON reply for a provider route.
---@param value table
---@param status? integer default 200
---@return table
function M.json_route(value, status)
  return { status = status or 200, headers = { ["Content-Type"] = "application/json" }, body = vim.json.encode(value) }
end

---A request file's lines that send a Bearer token from the auth entry "auth-id" to a URL.
---@param url string
---@param variable? string the variable to use, default the token variable
---@return string[]
function M.bearer_lines(url, variable)
  return { "GET " .. url, "Authorization: Bearer " .. (variable or '{{$auth.token("auth-id")}}') }
end

---Makes the clipboard a real program: the plugin's copy to the + register runs a shell command that writes what it is
---given to a file. The pinned runtime has no clipboard tool, so this is the only clipboard the test can observe.
---@param dir string
---@return string the file that receives the clipboard text
function M.file_clipboard(dir)
  local out = dir .. "/clipboard.txt"
  vim.g.clipboard = {
    name = "kulala-e2e-file",
    copy = { ["+"] = { "sh", "-c", "cat > '" .. out .. "'" }, ["*"] = { "sh", "-c", "cat > '" .. out .. "'" } },
    paste = { ["+"] = { "sh", "-c", "cat '" .. out .. "'" }, ["*"] = { "sh", "-c", "cat '" .. out .. "'" } },
    cache_enabled = 0,
  }
  return out
end

---@param path string
---@return string[] the lines of a file that a test recorded
function M.lines(path)
  local text = M.read(path) or ""
  local out = vim.split(text, "\n", { plain = true })
  if out[#out] == "" then table.remove(out) end
  return out
end

return M
