-- Helpers for the end-to-end level. Nothing here mocks curl, the file system or Neovim: the plugin runs the real curl
-- binary against an HTTP server that this file starts on the loopback address with vim.uv. The server binds port 0, so
-- the system picks a free port, and it records every request it receives, so a test can assert what actually arrived.
local CMD = require("kulala.cmd")
local DB = require("kulala.db")
local GLOBALS = require("kulala.globals")
local replace = require("test_helper.replace").replace

local M = {}

-- The folder the run started in: the repository root. The plugin's news view changes the folder with :lcd, which would
-- leave every later test in another folder; M.restore_cwd puts it back.
local START_DIR = assert(vim.uv.cwd())

local HOST = "127.0.0.1"
local DEFAULT_TIMEOUT_MS = 10000
local REASONS = {
  [200] = "OK",
  [201] = "Created",
  [204] = "No Content",
  [404] = "Not Found",
  [500] = "Internal Server Error",
}

---Parses one HTTP/1.x request from the bytes read so far. It returns nil until the whole request has arrived.
---@param raw string
---@return kulala.test.ReceivedRequest?
local function parse_request(raw)
  local head_end = raw:find("\r\n\r\n", 1, true)
  if not head_end then return nil end

  local lines = vim.split(raw:sub(1, head_end - 1), "\r\n", { plain = true })
  local method, target = lines[1]:match("^(%S+)%s+(%S+)")
  local headers = {}
  for i = 2, #lines do
    local name, value = lines[i]:match("^([^:]+):%s*(.-)%s*$")
    if name then headers[name:lower()] = value end
  end

  local body_start = head_end + 4
  local length = tonumber(headers["content-length"] or "0") or 0
  if #raw < body_start - 1 + length then return nil end

  return {
    method = method,
    target = target,
    path = target and target:match("^[^?]*"),
    headers = headers,
    body = raw:sub(body_start, body_start - 1 + length),
  }
end

---Frames one chunk of a chunked response body.
local function chunk_frame(text)
  return ("%x\r\n%s\r\n"):format(#text, text)
end

---Starts an HTTP server on 127.0.0.1 at a free port. A route is keyed "METHOD /path", where the path has no query, and
---gives the status, the extra headers and the body to send. A request with no route gets a 404.
---@param routes table<string, kulala.test.Route>
---@return kulala.test.Server server with port, requests (every request received, in order), url(path) and stop()
function M.start_server(routes)
  local server = assert(vim.uv.new_tcp())
  assert(server:bind(HOST, 0)) -- port 0: the system picks a free port
  local port = assert(server:getsockname()).port
  local clients, received, held = {}, {}, {}

  local function finish(client)
    clients[client] = nil
    if not client:is_closing() then client:close() end
  end

  local function reply_now(client, request)
    local route = routes[(request.method or "") .. " " .. (request.path or "")] or { status = 404, body = "no route" }
    if route.hang then return end -- reads the request and never answers, like a server that is too slow
    local body = route.body or ""
    local headers =
      vim.tbl_extend("force", { ["Content-Length"] = tostring(#body), Connection = "close" }, route.headers or {})
    if route.chunks then
      headers["Content-Length"] = nil
      headers["Transfer-Encoding"] = "chunked"
    end
    local head = { ("HTTP/1.1 %d %s"):format(route.status, REASONS[route.status] or "Status") }
    for name, value in pairs(headers) do
      -- a header may hold several values, one line each, as a repeated header does
      for _, v in ipairs(type(value) == "table" and value or { value }) do
        head[#head + 1] = name .. ": " .. v
      end
    end
    local head_text = table.concat(head, "\r\n") .. "\r\n\r\n"
    if route.chunks then
      -- the first chunk goes out at once; the rest wait for handle.release, so a test sees the first chunk alone
      client:write(head_text .. chunk_frame(route.chunks[1]))
      held[#held + 1] = { client = client, rest = vim.list_slice(route.chunks, 2) }
      return
    end
    client:write(head_text .. body, function()
      finish(client)
    end)
  end

  -- A route with delay_ms answers after that many milliseconds, so a test sees a request that is still running.
  local function reply(client, request)
    local route = routes[(request.method or "") .. " " .. (request.path or "")]
    if route and route.delay_ms then
      vim.defer_fn(function()
        if not client:is_closing() then reply_now(client, request) end
      end, route.delay_ms)
      return
    end
    reply_now(client, request)
  end

  assert(server:listen(64, function(err)
    assert(not err, err)
    local client = assert(vim.uv.new_tcp())
    clients[client] = true
    server:accept(client)

    local raw, answered = "", false
    client:read_start(function(read_err, chunk)
      if read_err or not chunk then return finish(client) end
      if answered then return end
      raw = raw .. chunk
      local request = parse_request(raw)
      if not request then return end
      answered = true
      client:read_stop()
      request.received_at = vim.uv.hrtime()
      received[#received + 1] = request
      reply(client, request)
    end)
  end))

  local handle = { port = port, requests = received }

  function handle.url(path)
    return ("http://%s:%d%s"):format(HOST, port, path)
  end

  ---Sends the held chunks of every chunked route, then ends each body.
  function handle.release()
    for _, item in ipairs(held) do
      local frames = {}
      for _, text in ipairs(item.rest) do
        frames[#frames + 1] = chunk_frame(text)
      end
      item.client:write(table.concat(frames) .. "0\r\n\r\n", function()
        finish(item.client)
      end)
    end
    held = {}
  end

  function handle.stop()
    for client in pairs(clients) do
      finish(client)
    end
    if not server:is_closing() then server:close() end
  end

  return handle
end

-- Child processes that a test starts: TLS proxies, node proxies and child Neovim processes. M.track records one, and
-- M.stop_child kills it and waits until it has exited. M.finish stops every tracked child, then asserts that each child it
-- stopped is gone, so a child cannot outlive its test.
local CHILD_EXIT_MS = 5000
local tracked = {} -- proc -> true, for each child that has not been stopped yet
local stopped_pids = {} -- the pids stopped since the last check
local node_path

---Records a child process started with vim.system, so that M.finish stops it when its test does not.
---@param proc table the value vim.system returned
---@return table the same process
function M.track(proc)
  tracked[proc] = true
  return proc
end

---Returns the pids of the processes that a process started, so that a grandchild, such as the real node behind a
---shim, is stopped with it. It returns none when pgrep is not installed.
---@param pid integer
---@return integer[]
local function child_pids(pid)
  local ok, found = pcall(function()
    return vim.system({ "pgrep", "-P", tostring(pid) }, { text = true }):wait(5000)
  end)
  local pids = {}
  if ok and found.code == 0 then
    for digits in found.stdout:gmatch("%d+") do
      pids[#pids + 1] = tonumber(digits)
    end
  end
  return pids
end

---Kills a child process and the processes it started. Each gets SIGTERM, then SIGKILL if it is still running after
---CHILD_EXIT_MS, and M.stop_child waits until each has gone. Stopping a child twice does no harm.
---@param proc table the value vim.system returned
function M.stop_child(proc)
  tracked[proc] = nil
  local pids = { proc.pid }
  for _, pid in ipairs(child_pids(proc.pid)) do
    pids[#pids + 1] = pid
  end
  for _, pid in ipairs(pids) do
    vim.uv.kill(pid, 15)
  end
  proc:wait(CHILD_EXIT_MS) -- reaps the child; vim.system sends SIGKILL when it has not exited in time
  for _, pid in ipairs(pids) do
    local gone = vim.wait(CHILD_EXIT_MS, function()
      return vim.uv.kill(pid, 0) ~= 0
    end, 20)
    if not gone then vim.uv.kill(pid, 9) end
    stopped_pids[#stopped_pids + 1] = pid
  end
end

---Stops every tracked child.
function M.stop_children()
  for proc in pairs(tracked) do
    M.stop_child(proc)
  end
end

---Asserts that no child stopped since the last check is still running. M.finish calls it, so a test that leaves a child
---behind fails in its own after_each.
function M.assert_no_child_left()
  local left = {}
  for _, pid in ipairs(stopped_pids) do
    local exited = vim.wait(CHILD_EXIT_MS, function()
      return vim.uv.kill(pid, 0) ~= 0
    end, 20)
    if not exited then left[#left + 1] = tostring(pid) end
  end
  stopped_pids = {}
  assert(#left == 0, "child process still running after its test: " .. table.concat(left, ", "))
end

---Returns the node binary itself. A version manager's node shim, such as volta's, starts node as its own child and does
---not pass SIGTERM on, so a proxy started through the shim would outlive its test. Node reports its own path, and the
---proxies run that binary directly.
---@return string
function M.node_binary()
  if not node_path then
    local found = vim.system({ "node", "-p", "process.execPath" }, { text = true }):wait(30000)
    assert(found.code == 0, "node could not report its path: " .. (found.stderr or ""))
    node_path = vim.trim(found.stdout)
  end
  return node_path
end

---Pumps the event loop until the predicate holds, so the plugin's callbacks and the server can run. It fails with the
---name of what it waited for when the timeout passes first.
---@param what string
---@param predicate fun(): boolean
---@param timeout_ms? integer
function M.wait_for(what, predicate, timeout_ms)
  timeout_ms = timeout_ms or DEFAULT_TIMEOUT_MS
  if not vim.wait(timeout_ms, predicate, 20) then
    error(("timed out after %d ms waiting for %s"):format(timeout_ms, what), 2)
  end
end

---Waits until the plugin has shown the response of a run that began with `before` responses in its history.
---@param before integer
function M.wait_for_response(before)
  M.wait_for("the response to be shown", function()
    return #DB.global_data.responses > before and CMD.queue.status ~= "running" and vim.fn.bufnr(GLOBALS.UI_ID) > 0
  end)
end

---Returns the text the plugin shows in its result buffer.
---@return string
function M.result_text()
  local buf = vim.fn.bufnr(GLOBALS.UI_ID)
  assert(buf > 0, "the plugin showed no result buffer")
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

---Deletes every buffer, so the next test starts with no file, result or request buffer open.
function M.wipe_buffers()
  M.flush_scheduled()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

---Runs the callbacks that are already scheduled, so that none of them runs after the buffers it names are deleted.
function M.flush_scheduled()
  local ran = false
  vim.schedule(function()
    ran = true
  end)
  M.wait_for("the scheduled callbacks to run", function()
    return ran
  end, 5000)
end

---Puts the process and every window back in the folder the run started in.
function M.restore_cwd()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    vim.api.nvim_win_call(win, function()
      if vim.fn.haslocaldir() ~= 0 then vim.cmd("lcd " .. vim.fn.fnameescape(START_DIR)) end
    end)
  end
  if vim.uv.cwd() ~= START_DIR then vim.cmd("cd " .. vim.fn.fnameescape(START_DIR)) end
end

---Discards the keys typed ahead that no prompt read, so that a test cannot answer with a key an earlier test left.
function M.drain_typeahead()
  while vim.fn.getchar(0) ~= 0 do
    -- each call takes one key; the loop ends when none is left
  end
end

---Gives a test a fresh configuration through the plugin's own setup, and a clean set of buffers.
---@param opts? table options passed to require("kulala").setup; the rest take their defaults
function M.fresh_state(opts)
  M.restore_log()
  M.restore_prompts()
  M.restore_confirm()
  M.restore_cwd()
  M.drain_typeahead()
  M.wipe_buffers()
  DB.global_data.responses = {}
  DB.global_data.current_response_pos = 0
  DB.global_data.previous_response_pos = 0
  require("kulala").setup(opts or {})
  require("kulala").scripts_clear_global() -- a global script variable set by an earlier test would reach this one
end

---Writes lines to a new request.http file in its own scratch folder and edits it, as a user would open it. It returns
---the folder, which M.finish removes.
---@param lines string[]
---@return string
function M.open_http_file(lines)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/request.http"
  vim.fn.writefile(lines, path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  return dir
end

---Ends a test: waits for the run to settle, stops the server, wipes the buffers and removes the scratch folder.
---@param server? table the value from M.start_server
---@param dir? string the folder from M.open_http_file
function M.finish(server, dir)
  pcall(M.wait_for, "the run to settle", function()
    return CMD.queue.status ~= "running"
  end)
  if server then server.stop() end
  M.stop_children()
  M.wipe_buffers()
  M.restore_cwd()
  M.drain_typeahead()
  if dir then vim.fn.delete(dir, "rf") end
  M.assert_no_child_left()
end

---Records every message the plugin logs, with its level, and still logs it. Headless Neovim prints a log line
---without vim.notify, so the recorder wraps the plugin's own logger, the one place that every note passes through.
---The recorder stays until the next fresh_state or M.restore_log.
---@return table notices a list of { message, level }, filled as the run goes
function M.record_log()
  M.restore_log()
  local logger = require("kulala.logger")
  local notices = {}
  local original = logger.log
  M._original_log = { logger = logger, fn = original }
  replace(logger, "log", function(message, level, opts)
    notices[#notices + 1] = { message = message, level = level or vim.log.levels.INFO }
    return original(message, level, opts)
  end)
  return notices
end

---Puts back the logger function that M.record_log replaced, if it replaced one.
function M.restore_log()
  if M._original_log then
    M._original_log.logger.log = M._original_log.fn
    M._original_log = nil
  end
end

---Types text at the next input prompt, as the user would; a trailing Enter confirms it. Use "\27" to cancel.
---@param text string
---@param confirm? boolean send Enter after the text (default true)
function M.type_at_prompt(text, confirm)
  local keys = confirm == false and text or (text .. "\r")
  vim.api.nvim_feedkeys(keys, "t", false)
end

---Starts a TLS proxy process (node) on 127.0.0.1. It takes HTTPS from curl and passes the decrypted bytes to `server`,
---so every request still reaches the same recording server, now over real TLS. The curl options route each host name in
---`hosts` to the proxy, so a request to https://api.example.com/status reaches it without a DNS lookup.
---@param server table the value from M.start_server
---@param hosts string[] the host names the requests use, such as api.example.com
---@return table with port, curl_options (for additional_curl_options) and stop()
function M.start_tls(server, hosts)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local key, cert = dir .. "/key.pem", dir .. "/cert.pem"
  local made = vim
    .system({
      "openssl",
      "req",
      "-x509",
      "-newkey",
      "rsa:2048",
      "-nodes",
      "-keyout",
      key,
      "-out",
      cert,
      "-days",
      "1",
      "-subj",
      "/CN=localhost",
    }, { text = true })
    :wait(30000)
  assert(made.code == 0, "openssl could not make a test certificate: " .. (made.stderr or ""))

  local port
  local proxy = M.track(vim.system({
    M.node_binary(),
    debug.getinfo(1, "S").source:sub(2):gsub("[^/]*$", "") .. "tls-proxy.mjs",
    cert,
    key,
    tostring(server.port),
  }, {
    stdout = function(_, data)
      if data and not port then port = tonumber(data:match("%d+")) end
    end,
  }))
  local listening, err = pcall(M.wait_for, "the TLS proxy to listen", function()
    return port ~= nil
  end)
  if not listening then
    M.stop_child(proxy)
    error(err, 0)
  end

  local options = {}
  for _, host in ipairs(hosts) do
    vim.list_extend(options, { "--connect-to", ("%s:443:127.0.0.1:%d"):format(host, port) })
  end
  table.insert(options, "--insecure") -- the certificate is made for this test only

  return {
    port = port,
    curl_options = options,
    stop = function()
      M.stop_child(proxy)
      vim.fn.delete(dir, "rf")
    end,
  }
end

---Records every prompt the plugin shows, with whether the input is hidden, and still shows it. The recorder passes each
---prompt to the real input function, so the user still types the answer. It stays until the next fresh_state.
---@return table prompts a list of { prompt, secret }, filled as the run goes
function M.record_prompts()
  M.restore_prompts()
  local input, inputsecret = vim.fn.input, vim.fn.inputsecret
  local prompts = {}
  M._original_prompts = { input = input, inputsecret = inputsecret }
  replace(vim.fn, "input", function(prompt, ...)
    prompts[#prompts + 1] = { prompt = prompt, secret = false }
    return input(prompt, ...)
  end)
  replace(vim.fn, "inputsecret", function(prompt, ...)
    prompts[#prompts + 1] = { prompt = prompt, secret = true }
    return inputsecret(prompt, ...)
  end)
  return prompts
end

---Puts back the input functions that M.record_prompts replaced, if it replaced them.
function M.restore_prompts()
  if M._original_prompts then
    vim.fn.input = M._original_prompts.input
    vim.fn.inputsecret = M._original_prompts.inputsecret
    M._original_prompts = nil
  end
end

---Answers each question the plugin asks with vim.fn.confirm, with the given answer, and records the question. The answer
---is returned without reading any key, as in this headless Neovim, so no key is left over for a later prompt. The
---recorder stays until the next fresh_state or M.restore_confirm.
---@param answer integer the choice number the question returns, such as 2 for "No"
---@return table questions a list of { message, choices }, filled as the run goes
function M.record_confirm(answer)
  M.restore_confirm()
  local questions = {}
  M._original_confirm = vim.fn.confirm
  replace(vim.fn, "confirm", function(message, choices)
    questions[#questions + 1] = { message = message, choices = choices }
    return answer
  end)
  return questions
end

---Puts back the confirm function that M.record_confirm replaced, if it replaced one.
function M.restore_confirm()
  if M._original_confirm then
    vim.fn.confirm = M._original_confirm
    M._original_confirm = nil
  end
end

---Waits until the queue of requests is no longer running, so a test can read what was sent.
function M.wait_for_settle()
  M.wait_for("the run to settle", function()
    return CMD.queue.status ~= "running"
  end)
end

return M
