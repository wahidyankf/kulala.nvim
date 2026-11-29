-- Helpers for the end-to-end script scenarios (specs/behaviours/script-*.feature). The plugin runs for real: real curl,
-- real node for JavaScript scripts, real Lua for Lua scripts, and real files under a scratch folder. The servers here
-- start on 127.0.0.1 with vim.uv on port 0, so the system picks a free port. A server can answer a route with a list of
-- responses (one per request, the last one repeated), with repeated headers, with a delay, or with chunks that it holds
-- until the test releases them. Each server records every request it receives.
local CMD = require("kulala.cmd")
local DB = require("kulala.db")
local helper = require("e2e.helper")
local kulala = require("kulala")

local M = {}

local HOST = "127.0.0.1"
local REASONS = {
  [200] = "OK",
  [201] = "Created",
  [204] = "No Content",
  [400] = "Bad Request",
  [404] = "Not Found",
  [500] = "Internal Server Error",
}

---Parses one HTTP/1.x request from the bytes read so far. It returns nil until the whole request has arrived.
---@param raw string
---@return table|nil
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

---The response to send for the n-th request of a route. A route is one response table, or a list of them.
local function pick(entry, n)
  if entry[1] ~= nil then return entry[math.min(n, #entry)] end
  return entry
end

---Builds the status line and the headers. A header list is a list of { name, value } pairs, so a name may repeat.
local function head_text(spec, chunked)
  local status = spec.status or 200
  local lines = { ("HTTP/1.1 %d %s"):format(status, REASONS[status] or "Status") }
  local pairs_ = {}
  if spec.headers and spec.headers[1] ~= nil then
    for _, pair in ipairs(spec.headers) do
      pairs_[#pairs_ + 1] = pair
    end
  else
    for name, value in pairs(spec.headers or {}) do
      pairs_[#pairs_ + 1] = { name, value }
    end
  end
  if chunked then
    pairs_[#pairs_ + 1] = { "Transfer-Encoding", "chunked" }
  else
    pairs_[#pairs_ + 1] = { "Content-Length", tostring(#(spec.body or "")) }
  end
  pairs_[#pairs_ + 1] = { "Connection", "close" }
  for _, pair in ipairs(pairs_) do
    lines[#lines + 1] = pair[1] .. ": " .. pair[2]
  end
  return table.concat(lines, "\r\n") .. "\r\n\r\n"
end

---Starts a server on 127.0.0.1 at a free port. A route is keyed "METHOD /path" (no query). A route value is a
---response table { status, headers, body, delay_ms, chunks, hold_after } or a list of them, answered in order. A
---chunked response sends its first hold_after chunks, then waits until handle.release() sends the rest, so a test can
---check what the plugin shows while the response is still open. A request with no route gets a 404.
---@param routes table<string, table|table[]>
---@return table handle with port, requests (every request received, in order), url(path), release() and stop()
function M.start_server(routes)
  local server = assert(vim.uv.new_tcp())
  assert(server:bind(HOST, 0))
  local port = assert(server:getsockname()).port
  local clients, timers, held, served = {}, {}, {}, {}
  local handle = { port = port, requests = {}, finished_last_chunk = false }

  local function close_client(client)
    clients[client] = nil
    if not client:is_closing() then client:close() end
  end

  local function respond(client, spec)
    if not spec.chunks then
      client:write(head_text(spec, false) .. (spec.body or ""), function()
        close_client(client)
      end)
      return
    end

    local function chunk_bytes(text)
      return ("%x\r\n%s\r\n"):format(#text, text)
    end

    local hold_after = spec.hold_after or #spec.chunks
    local first = { head_text(spec, true) }
    for i = 1, math.min(hold_after, #spec.chunks) do
      first[#first + 1] = chunk_bytes(spec.chunks[i])
    end
    client:write(table.concat(first))

    local function send_rest()
      local rest = {}
      for i = hold_after + 1, #spec.chunks do
        rest[#rest + 1] = chunk_bytes(spec.chunks[i])
      end
      rest[#rest + 1] = "0\r\n\r\n"
      handle.finished_last_chunk = true
      if not client:is_closing() then
        client:write(table.concat(rest), function()
          close_client(client)
        end)
      end
    end

    if hold_after < #spec.chunks then
      held[#held + 1] = send_rest
    else
      send_rest()
    end
  end

  local function reply_later(client, spec)
    if not spec.delay_ms then return respond(client, spec) end
    local timer = assert(vim.uv.new_timer())
    timers[timer] = true
    timer:start(spec.delay_ms, 0, function()
      timer:stop()
      timer:close()
      timers[timer] = nil
      if not client:is_closing() then respond(client, spec) end
    end)
  end

  local function route_for(request)
    local key = (request.method or "") .. " " .. (request.path or "")
    local entry = routes[key]
    if not entry then return { status = 404, body = "no route" } end
    served[key] = (served[key] or 0) + 1
    return pick(entry, served[key])
  end

  assert(server:listen(64, function(err)
    assert(not err, err)
    local client = assert(vim.uv.new_tcp())
    clients[client] = true
    server:accept(client)

    local raw, answered = "", false
    client:read_start(function(read_err, chunk)
      if read_err or not chunk then return close_client(client) end
      if answered then return end
      raw = raw .. chunk
      local request = parse_request(raw)
      if not request then return end
      answered = true
      client:read_stop()
      handle.requests[#handle.requests + 1] = request
      reply_later(client, route_for(request))
    end)
  end))

  function handle.url(path)
    return ("http://%s:%d%s"):format(HOST, port, path)
  end

  ---Sends the rest of the chunked response that is being held.
  function handle.release()
    local pending = held
    held = {}
    for _, send in ipairs(pending) do
      send()
    end
  end

  function handle.stop()
    held = {}
    for timer in pairs(timers) do
      if not timer:is_closing() then
        timer:stop()
        timer:close()
      end
    end
    timers = {}
    for client in pairs(clients) do
      close_client(client)
    end
    if not server:is_closing() then server:close() end
  end

  return handle
end

---Clears the plugin state a scenario could read from an earlier one: responses, the globals of the scripts, and the
---message history. The configuration is the plugin's own setup.
---@param opts? table passed to require("kulala").setup
function M.fresh(opts)
  helper.fresh_state(opts)
  DB.global_data.responses = {}
  DB.global_data.current_response_pos = 0
  DB.global_data.previous_response_pos = 0
  kulala.scripts_clear_global()
  vim.g.kulala_selected_env = nil
  vim.cmd("messages clear")
end

---Gives the running configuration its own copy of the contenttypes settings. The configuration takes the default
---table itself for every key a setup does not set, so an in-place change would stay in the defaults for later tests.
---@return table the copy, which the test may change
function M.own_contenttypes()
  local CONFIG = require("kulala.config")
  CONFIG.options.contenttypes = vim.deepcopy(CONFIG.options.contenttypes)
  return CONFIG.options.contenttypes
end

---Writes files under a new scratch folder and edits the main file, as a user would open it. It returns the folder,
---which helper.finish removes.
---@param files table<string, string[]> relative path to lines
---@param main string the relative path of the file to edit
---@return string
function M.open_scratch(files, main)
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  for rel, lines in pairs(files) do
    local path = root .. "/" .. rel
    local flat = {}
    for _, line in ipairs(lines) do
      -- writefile stores an embedded newline as a NUL byte, so each line is split first
      vim.list_extend(flat, vim.split(line, "\n", { plain = true }))
    end
    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    vim.fn.writefile(flat, path)
  end
  vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. main))
  return root
end

---Waits until the plugin has finished its run and stored at least count responses.
---@param count integer
function M.wait_settled(count)
  helper.wait_for("the run to settle with " .. count .. " stored response(s)", function()
    return CMD.queue.status ~= "running" and #DB.global_data.responses >= count
  end)
end

---Returns the stored responses, oldest first.
---@return table[]
function M.responses()
  return DB.global_data.responses
end

---Returns the last stored response.
---@return table|nil
function M.last_response()
  return DB.global_data.responses[#DB.global_data.responses]
end

---Returns the text of the message history, where the plugin's notices and script prints appear.
---@return string
function M.messages()
  return vim.api.nvim_exec2("messages", { output = true }).output
end

---Returns true when the message history holds the plain text.
---@param text string
---@return boolean
function M.has_message(text)
  return M.messages():find(text, 1, true) ~= nil
end

---Shows the run report and returns the lines it shows.
---@return string
function M.report_text()
  require("kulala.ui").show_report()
  return helper.result_text()
end

---Runs a request file in a child Neovim process whose PATH is path_value. The engine looks node up once, when Neovim
---loads the plugin, so only a fresh process shows what a user without node sees. The child writes its message
---history to out_path when its run ends. It returns the vim.system handle, which the test waits on.
---@param request_path string
---@param path_value string
---@param out_path string
---@return table
function M.run_in_child(request_path, path_value, out_path)
  local root = vim.uv.cwd()
  local site = root .. "/.tests/data/nvim/site"
  local script = out_path .. ".lua"
  local source = table.concat({
    ("vim.opt.rtp:prepend(%q)"):format(root),
    ("vim.opt.rtp:append(%q)"):format(site),
    'require("kulala").setup({ debug = 4 })',
    ("vim.cmd.edit(vim.fn.fnameescape(%q))"):format(request_path),
    'require("kulala").run()',
    'vim.wait(10000, function() return require("kulala.cmd").queue.status ~= "running" end, 20)',
    'local text = vim.api.nvim_exec2("messages", { output = true }).output',
    ("local file = assert(io.open(%q, 'w'))"):format(out_path),
    "file:write(text)",
    "file:close()",
    'vim.cmd("qall!")',
  }, "\n")
  vim.fn.writefile(vim.split(source, "\n"), script)
  return vim.system({ vim.v.progpath, "-l", script }, { env = { PATH = path_value }, text = true })
end

---Reads a file the plugin wrote, as text.
---@param path string
---@return string
function M.read(path)
  return table.concat(vim.fn.readfile(path), "\n")
end

return M
