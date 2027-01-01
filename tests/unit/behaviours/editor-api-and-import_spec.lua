-- Unit binding for editor-api-and-import.feature.
-- Behaviour unit specs. Hermetic: every boundary is a double for one test (see tests/unit/README.md).
local Api = require("kulala.api")
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Fmt = require("kulala.formatter.fmt")
local Fs = require("kulala.utils.fs")
local GLOBALS = require("kulala.globals")
local KEYMAPS = require("kulala.config.keymaps")
local Kulala = require("kulala")
-- The plugin modules load here, before the hermetic unit helper is installed for a test.

-- Opens the content of an in-memory file as a buffer named by its path, as `:edit` does for an existing file.
local function edit_double(path)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  vim.cmd("noautocmd file " .. path)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(D.files[path] or "", "\n", { plain = true }))
  D.bufs[#D.bufs + 1] = buf
end

local function has(text, part)
  return text:find(part, 1, true) ~= nil
end

local function messages_have(part)
  return vim.iter(D.messages):any(function(m)
    return has(m, part)
  end)
end

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function count_requests(lines)
  return vim
    .iter(lines)
    ---@param line string
    :filter(function(line)
      return line:match("^%u+ https?://") ~= nil
    end)
    :totable()
end

-- Opens a scratch buffer named as an .http file in the in-memory file system, and makes it current.
local function open_http(lines, name)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, name or ("/unit/doc-" .. buf .. ".http"))
  vim.api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = "http"
  DB.set_current_buffer(buf)
  return buf
end

-- The global keymap names of the defaults, so that only the keymaps this file creates are removed afterwards.
local KEYMAP_NAMES = vim.tbl_keys(KEYMAPS.default_global_keymaps)

local function drop_global_keymaps()
  for _, mode in ipairs { "n", "v" } do
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      if map.desc and vim.tbl_contains(KEYMAP_NAMES, map.desc) then pcall(vim.api.nvim_del_keymap, mode, map.lhs) end
    end
  end
end

-- A key press runs through the real keymaps: "x" executes the typed keys before the call returns.
local function press(keys)
  vim.api.nvim_feedkeys(keys, "mx", false)
end

local EXPORT_SOURCE = { "GET https://example.test/one", "", "###", "", "POST https://example.test/two" }

-- The formatter process (kulala-fmt) is replaced: it writes the converted document to the path it names last.
local CONVERTED = {
  postman = { "GET https://example.test/one", "", "###", "", "POST https://example.test/two" },
  openapi = { "GET https://example.test/one", "", "###", "", "POST https://example.test/two" },
  bruno = { "GET https://example.test/one", "", "###", "", "POST https://example.test/two" },
}

local function formatter_double(cmd)
  local from = cmd[#cmd - 1]
  local path = cmd[#cmd]
  local out = "/unit/import/converted-" .. from .. ".http"
  D.files[out] = table.concat(CONVERTED[from], "\n")
  return {
    wait = function()
      return {
        code = 0,
        signal = 0,
        stdout = "Converted " .. from .. " collection " .. path .. " to " .. out .. "\n",
        stderr = "",
      }
    end,
  }
end

describe("editor API and import", function()
  before_each(function()
    D.install()
    CONFIG.set { debug = 3 }
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
    stub(vim.fn, "strftime", function()
      return "2023-11-14 22:13:20" -- the report summary's time, fixed for the test
    end)
    stub(vim.cmd, "edit", edit_double)
    stub(vim.fn, "isdirectory", function(path)
      return path == "/unit/export/folder" and 1 or 0 -- the only directory of the in-memory file system
    end)
  end)

  after_each(function()
    drop_global_keymaps()
    CONFIG.set { global_keymaps = false }
    KEYMAPS.setup_global_keymaps()
    vim.api.nvim_create_augroup("Kulala filetype setup for *.rest", { clear = true })
    Api.events.after_request = {}
    Api.events.after_next_request = {}
    D.reset()
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: The g key downloads the GraphQL schema next to the http file
  it("saves the GraphQL schema in the folder of the http file when g is pressed on the request", function()
    CONFIG.set { global_keymaps = true, global_keymaps_prefix = "" }
    KEYMAPS.setup_global_keymaps()
    local endpoint = "https://graphql.example.test/graphql"
    local schema = '{"data":{"__schema":{"types":[{"name":"Query"}]}}}'
    D.cur_dir = "/unit/http"
    D.files[Fs.get_plugin_path { "graphql", "introspection.graphql" }] =
      "query IntrospectionQuery { __schema { types { name } } }"
    D.replies[endpoint] = { body = schema, code = 0 }
    open_http(
      { "POST " .. endpoint, "X-REQUEST-TYPE: GraphQL", "", "query { __schema { types { name } } }" },
      "/unit/http/schema.http"
    )

    press("g")

    local saved = "/unit/http/graphql.example.test.graphql-schema.json"
    assert.are.equal(schema, D.files[saved])
    assert.is_true(messages_have("Schema downloaded to " .. saved))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: after_request callbacks receive the headers, body and response
  it("passes the headers, the body and the response of a 200 request to the after_request callback", function()
    D.replies["*"] = {
      headers = "HTTP/1.1 200 OK\nContent-Type: text/plain\n\n",
      body = "hello world",
      code = 0,
      stats = '{ "response_code": 200 }',
    }
    local received = {}
    Api.on("after_request", function(args)
      table.insert(received, args)
    end)

    D.run { "GET https://example.test/status" }

    assert.are.equal(1, #received)
    assert.is_true(has(received[1].headers, "Content-Type: text/plain"), vim.inspect(received[1].headers))
    assert.are.equal("hello world", received[1].body)
    assert.are.equal(200, received[1].response.response_code)
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: after_next_request callbacks run for one request only
  it("runs the after_next_request callback for the first of two requests only", function()
    D.replies["*"] = { headers = "HTTP/1.1 200 OK\n\n", body = "ok", code = 0, stats = '{ "response_code": 200 }' }
    local urls = {}
    Api.on("after_next_request", function(args)
      table.insert(urls, args.response.url)
    end)

    D.run { "GET https://example.test/one", "###", "GET https://example.test/two" }

    assert.are.equal(1, #urls)
    assert.is_true(has(urls[1], "/one"), vim.inspect(urls))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: An unknown event name logs an Invalid event name error
  it("logs Invalid event name: bogus and registers no callback for the event bogus", function()
    Api.on("bogus", function() end)

    assert.is_true(messages_have("Invalid event name: bogus"))
    assert.is_nil(Api.events.bogus)
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Version command shows the Kulala and Neovim versions
  it("shows an info message with the Kulala version and the Neovim version", function()
    Kulala.version()

    assert.is_true(messages_have("Kulala version: " .. GLOBALS.VERSION))
    assert.is_true(messages_have("Neovim version:"))
    assert.is_true(messages_have("NVIM v"))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Importing a collection creates http requests
  it("imports a Postman collection into a buffer that holds two requests", function()
    stub(Fmt, "check_formatter", true)
    stub(vim, "system", formatter_double)
    D.files["/unit/import/collection.json"] = '{"info":{"name":"demo"},"item":[{"name":"one"},{"name":"two"}]}'

    Kulala.import("postman")

    assert.are.equal(2, #count_requests(lines_of(0)), vim.inspect(lines_of(0)))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Importing a collection creates http requests
  it("imports an OpenAPI document into a buffer that holds two requests", function()
    stub(Fmt, "check_formatter", true)
    stub(vim, "system", formatter_double)
    D.files["/unit/import/openapi.yaml"] = "openapi: 3.0.0\n"

    Kulala.import("openapi")

    assert.are.equal(2, #count_requests(lines_of(0)), vim.inspect(lines_of(0)))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Importing a collection creates http requests
  it("imports a Bruno collection into a buffer that holds two requests", function()
    stub(Fmt, "check_formatter", true)
    stub(vim, "system", formatter_double)
    D.files["/unit/import/bruno/collection.bruno"] = "meta { name: demo }\n"

    Kulala.import("bruno")

    assert.are.equal(2, #count_requests(lines_of(0)), vim.inspect(lines_of(0)))
  end)

  -- Decodes the Postman collection that the export wrote to the in-memory file system, and returns its request URLs.
  local function exported_urls(path)
    local collection = vim.json.decode(D.files[path])
    local urls = {}
    for _, group in ipairs(collection.item) do
      for _, item in ipairs(group.item) do
        table.insert(urls, item.request.url.raw or item.request.url)
      end
    end
    table.sort(urls)
    return urls
  end

  -- @scenario specs/behaviours/editor-api-and-import.feature: Exporting writes every request to a Postman collection
  it("writes a Postman collection that lists both requests of the current buffer", function()
    local name = "/unit/export/api.http"
    D.files[name] = table.concat(EXPORT_SOURCE, "\n")
    open_http(EXPORT_SOURCE, name)

    Kulala.export()

    assert.are.same({ "https://example.test/one", "https://example.test/two" }, exported_urls("/unit/export/api.json"))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Exporting writes every request to a Postman collection
  it("writes a Postman collection that lists both requests of the file", function()
    local name = "/unit/export/requests.http"
    D.files[name] = table.concat(EXPORT_SOURCE, "\n")

    Kulala.export(name)

    assert.are.same(
      { "https://example.test/one", "https://example.test/two" },
      exported_urls("/unit/export/requests.json")
    )
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Exporting writes every request to a Postman collection
  it("writes a Postman collection that lists the requests of every file in the folder", function()
    local folder = "/unit/export/folder"
    local files = { folder .. "/one.http", folder .. "/two.http" }
    D.files[files[1]] = "GET https://example.test/one"
    D.files[files[2]] = "POST https://example.test/two"
    stub(Fs, "find_all_http_files", function()
      return files
    end)

    Kulala.export(folder)

    assert.are.same({ "https://example.test/one", "https://example.test/two" }, exported_urls(folder .. "/folder.json"))
  end)
end)
