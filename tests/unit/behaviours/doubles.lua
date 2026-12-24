-- In-memory doubles for the unit binding of the HTTP behaviour scenarios (see tests/unit/README.md). Each boundary
-- is replaced for one test: the file system (the utils/fs wrappers and the file handle they open), the process
-- runner (vim.system), prompts (vim.fn.input and vim.fn.inputsecret), the environment, the clock and the random
-- source. A spec calls install() in before_each and reset() in after_each.
-- The names that the hermetic helper manages are replaced with rawset and not restored here: the helper puts the
-- real functions back after every test, as it does for its own stubs.

local Cmd = require("kulala.cmd")
local Config = require("kulala.config")
local Db = require("kulala.db")
local Doc = require("kulala.parser.document")
local Fs = require("kulala.utils.fs")

-- Captured when this module loads, before any test. They are used only with an explicit time, so they never read
-- the clock.
local real_date, real_time = os.date, os.time

local M = {
  files = {}, -- absolute path -> text: the whole in-memory file system
  events = {}, -- ordered log of prompts ("ask: ...", "secret: ...") and sends ("send: <url>")
  sent = {}, -- the curl command of every send, in order
  answers = {}, -- prompt text -> the answer; a prompt with no answer is cancelled ("")
  replies = {}, -- url (or "*") -> { headers, body, cookies, code, stats } that the curl double writes back
  messages = {}, -- what the logger printed
  os_env = {}, -- the OS environment
  random_calls = {}, -- every math.random call, as { low, high }
  bufs = {}, -- scratch buffers that runs created; reset() deletes them
  cur_dir = "/ws/http", -- directory of the current buffer
  now = 1700000000, -- the fixed clock, in Unix seconds (2023-11-14T22:13:20Z)
}

local hooked = {} -- { owner, key, value } put back by reset()
local rand_state, temp_no = 0, 0

local function hook(owner, key, value)
  table.insert(hooked, { owner = owner, key = key, value = rawget(owner, key) })
  owner[key] = value
end

local function flag_values(cmd)
  local values, previous = {}, nil
  for _, arg in ipairs(cmd) do
    if previous then values[previous] = arg end
    previous = arg
  end
  return values
end

-- The files named `name` in the current directory and each directory above it, nearest first.
function M.find_upward(name)
  local found, dir = {}, M.cur_dir
  while true do
    local path = (dir == "/" and "" or dir) .. "/" .. name
    if M.files[path] ~= nil then table.insert(found, path) end
    if dir == "/" then break end
    dir = dir:match("^(.*)/[^/]*$")
    if dir == "" then dir = "/" end
  end
  return found
end

local function temp_file(content)
  temp_no = temp_no + 1
  local path = "/unit/tmp/tmp-" .. temp_no
  M.files[path] = content or ""
  return path
end

-- The curl double: writes the reply the test chose to the files that the command names, then reports the exit status.
local function run_curl(cmd, on_exit)
  local url = cmd[#cmd]
  local reply = M.replies[url] or M.replies["*"] or {}
  local flags = flag_values(cmd)

  table.insert(M.sent, cmd)
  table.insert(M.events, "send: " .. url)

  if flags["-D"] then M.files[flags["-D"]] = reply.headers or "" end
  if flags["-o"] then M.files[flags["-o"]] = reply.body or "" end
  if flags["--cookie-jar"] then M.files[flags["--cookie-jar"]] = reply.cookies or "" end

  local stats = reply.stats or '{ "response_code": 200 }'
  if on_exit then on_exit { code = reply.code or 0, stdout = stats, stderr = "", signal = 0 } end
  return {}
end

-- Replaces every boundary for the test that follows, and clears the state that the test fills.
function M.install()
  M.files, M.events, M.sent, M.answers, M.replies, M.messages, M.os_env = {}, {}, {}, {}, {}, {}, {}
  M.random_calls, M.bufs, M.cur_dir, M.now = {}, {}, "/ws/http", 1700000000
  rand_state, temp_no = 0, 0

  hook(Config, "options", vim.deepcopy(Config.defaults))

  hook(Fs, "file_exists", function(path)
    return M.files[path] ~= nil
  end)
  hook(Fs, "read_file", function(path)
    return M.files[path]
  end)
  hook(Fs, "write_file", function(path, content, append)
    M.files[path] = append and ((M.files[path] or "") .. content) or content
    return true
  end)
  hook(Fs, "read_json", function(path)
    if not M.files[path] then return nil end
    local ok, value = pcall(vim.json.decode, M.files[path])
    return ok and value or nil
  end)
  hook(Fs, "write_json", function(path, value)
    M.files[path] = vim.json.encode(value)
    return true
  end)
  hook(Fs, "delete_file", function(path)
    M.files[path] = nil
    return true
  end)
  hook(Fs, "delete_dir", function(path)
    for file in pairs(M.files) do
      if file:sub(1, #path + 1) == path .. "/" then M.files[file] = nil end
    end
    return true
  end)
  hook(Fs, "find_file_in_parent_dirs", function(name)
    return M.find_upward(name)[1]
  end)
  hook(Fs, "find_files_in_parent_dirs", function(name)
    return M.find_upward(name)
  end)
  hook(Fs, "get_current_buffer_dir", function()
    return M.cur_dir
  end)
  hook(Fs, "get_binary_temp_file", temp_file)
  hook(Fs, "get_temp_file", temp_file)
  hook(Fs, "get_global_scripts_variables", function() end)
  hook(Fs, "get_request_scripts_variables", function() end)
  hook(Fs, "delete_request_scripts_files", function() end)
  hook(Fs, "delete_cached_files", function() end)
  hook(Fs, "ensure_dir_exists", function() end)
  hook(Fs, "open_handle", function(path)
    M.files[path] = M.files[path] or ""
    local handle = {}
    function handle.write(self, text)
      M.files[path] = M.files[path] .. text
      return self
    end
    function handle.close()
      return true
    end
    return handle
  end)

  hook(vim.fn, "input", function(prompt)
    table.insert(M.events, "ask: " .. prompt)
    return M.answers[prompt] or ""
  end)
  hook(vim.fn, "inputsecret", function(prompt)
    table.insert(M.events, "secret: " .. prompt)
    return M.answers[prompt] or ""
  end)
  hook(vim.fn, "environ", function()
    return vim.deepcopy(M.os_env)
  end)
  hook(vim, "print", function(...)
    for _, value in ipairs { ... } do
      table.insert(M.messages, tostring(value))
    end
  end)

  -- Managed names: see the header comment.
  rawset(os, "time", function(tbl)
    if tbl then return real_time(tbl) end
    return M.now
  end)
  rawset(os, "date", function(fmt, tm)
    return real_date(fmt, tm or M.now)
  end)
  rawset(math, "random", function(low, high)
    table.insert(M.random_calls, { low, high })
    rand_state = rand_state + 1
    return low + (rand_state * 7919) % (high - low + 1)
  end)
  rawset(vim.fn, "localtime", function()
    return M.now
  end)
  rawset(vim.fn, "strftime", function(fmt, time)
    -- Neovim reads a string time as a number, so "" is the epoch; a missing time is the fixed clock.
    local seconds = time == nil and M.now or tonumber(time) or 0
    return real_date(fmt, seconds)
  end)
  rawset(vim.fn, "getfsize", function(path)
    return M.files[path] and #M.files[path] or -1
  end)
  rawset(vim.fn, "executable", function()
    return 1
  end)
  rawset(vim.fn, "filereadable", function(path)
    return M.files[path] ~= nil and 1 or 0
  end)
  rawset(vim.fn, "readfile", function(path)
    local lines = vim.split(M.files[path] or "", "\n", { plain = true })
    if lines[#lines] == "" then table.remove(lines) end
    return lines
  end)
  rawset(vim.uv, "hrtime", function()
    return 0
  end)
  rawset(vim, "system", function(cmd, _, on_exit)
    return run_curl(cmd, on_exit)
  end)
end

-- Puts back every hooked name, deletes the scratch buffers and clears the plugin state that a test may have filled.
function M.reset()
  for i = #hooked, 1, -1 do
    local entry = hooked[i]
    entry.owner[entry.key] = entry.value
  end
  hooked = {}
  for _, buf in ipairs(M.bufs) do
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
  end
  M.bufs = {}
  Db.data, Db.current_buffer = nil, nil
  Db.global_data.responses = {}
  Db.global_data.previous_response_pos = 0 -- the report skips the responses before this index
  Db.global_data.replay = nil
  vim.g.kulala_selected_env = nil
end

-- Runs a document's requests in order through the real command queue, then waits until the queue has finished.
-- The document goes into buf when given, otherwise into a new scratch buffer.
-- Returns what the run produced: the send results, the ordered events, the sends and the last parsed request.
function M.run(lines, buf)
  if not buf then
    buf = vim.api.nvim_create_buf(false, true)
    table.insert(M.bufs, buf)
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_current_buf(buf)
  Db.set_current_buffer(buf)

  local requests = Doc.get_document(lines)
  local results, finished = {}, 0

  Cmd.run_parser(requests, 0, function(success)
    finished = finished + 1
    table.insert(results, success)
  end)

  vim.wait(2000, function()
    return finished >= #requests or (#Cmd.queue.tasks == 0 and Cmd.queue.status == "idle")
  end, 5)

  return {
    results = results,
    events = vim.deepcopy(M.events),
    sent = vim.deepcopy(M.sent),
    request = Db.find_unique("current_request"),
  }
end

-- The body that a sent command uploads, read from the body file that the command names.
function M.body_of(cmd)
  local flags = flag_values(cmd)
  local path = flags["--data-binary"] or flags["--data-urlencode"]
  return path and M.files[path:sub(2)]
end

-- The URL that a sent command carries (its last argument).
function M.url_of(cmd)
  return cmd[#cmd]
end

-- The kulala-fmt build inputs as the repository ships them: the submodule package, and an overlay whose one file
-- matches its manifest. The built formatter is present too, so a formatter check finds the build current.
local FMT_ROOT = Fs.get_plugin_root_dir()
local FMT_OVERLAY = Fs.join_paths(FMT_ROOT, "formatter", "fmt-overlay")
local FMT_CLI = Fs.join_paths(Fs.join_paths(Fs.get_plugin_tmp_dir(), "fmt"), "dist", "cli.cjs")

function M.formatter_build_current(package_text)
  M.files[FMT_ROOT .. "/../../fmt/package.json"] = package_text
  M.files[FMT_OVERLAY .. "/package.json"] = "overlay package"
  M.files[FMT_OVERLAY .. "/manifest.json"] =
    vim.json.encode { files = { ["package.json"] = vim.fn.sha256("overlay package") } }
  M.files[FMT_CLI] = "built"
end

return M
