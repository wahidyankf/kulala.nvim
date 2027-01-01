-- Unit binding for proto-graphql-schema.feature (contract C13). The request is parsed from a real in-memory buffer and
-- run through the real download. curl is a double: it writes the reply to the file that -o names, and it fails an HTTP
-- error page under -f, as curl does. The log is captured. No file, process or network is touched.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Fs = require("kulala.utils.fs")
local Graphql = require("kulala.graphql")
local KEYMAPS = require("kulala.config.keymaps")
local Logger = require("kulala.logger")
-- Loaded before any test runs: the first load of the plugin root reads its stdpath, which the hermetic helper refuses.
require("kulala")

local SCHEMA = '{"data":{"__schema":{"types":[{"name":"Query"}]}}}'
local ERROR_PAGE = "<html><body>500 Internal Server Error</body></html>"

-- The curl double's state: every command sent, and the reply that the test chose for the next send.
local sent, reply

local function flag_value(cmd, name)
  for i, arg in ipairs(cmd) do
    if arg == name then return cmd[i + 1] end
  end
end

local function has_flag(cmd, name)
  return vim.tbl_contains(cmd, name)
end

local function has_header(cmd, name, value)
  for i, arg in ipairs(cmd) do
    local header_name, header_value = (cmd[i - 1] == "-H" and arg or ""):match("^([^:]+):%s*(.-)%s*$")
    if header_name == name and header_value == value then return true end
  end
  return false
end

local function curl(cmd, _, on_exit)
  table.insert(sent, cmd)
  local status = reply.status or 200
  local code = reply.code or 0

  if status >= 400 and has_flag(cmd, "-f") then
    code = 22 -- curl with --fail exits with 22 on an HTTP error and saves no page
  elseif flag_value(cmd, "-o") then
    D.files[flag_value(cmd, "-o")] = reply.body or ""
  end

  local system = { code = code, stdout = "", stderr = "", signal = 0 }
  if on_exit then on_exit(system) end
  return {
    wait = function()
      return system
    end,
  }
end

local logged

local function has_log(level, fragment)
  ---@param entry kulala.test.Notice
  return vim.iter(logged):any(function(entry)
    return entry.level == level and entry.message:find(fragment, 1, true) ~= nil
  end)
end

-- Opens a scratch buffer named as the request file, and makes it current, as the editor does for an opened file.
local function open_http(lines, name)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, name)
  vim.api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = "http"
  DB.set_current_buffer(buf)
  return buf
end

describe("GraphQL schema download", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
    sent, reply, logged = {}, { status = 200, body = SCHEMA }, {}
    D.cur_dir = "/work/api"
    D.files[Fs.get_plugin_path { "graphql", "introspection.graphql" }] =
      "query IntrospectionQuery { __schema { types { name } } }"

    stub(vim, "system", curl)
    stub(vim.fn, "executable", 1)
    stub(Logger, "log", function(message, level)
      table.insert(logged, { message = message, level = level })
    end)
    CONFIG.set { debug = true }
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The schema is saved under the host name next to the request file
  it("saves the schema under the host name in the folder of the request file, and logs success", function()
    open_http(
      { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" },
      "/work/api/requests.http"
    )

    Graphql.download_schema()

    assert.are.equal(SCHEMA, D.files["/work/api/api.example.com.graphql-schema.json"])
    assert.is_true(has_log(vim.log.levels.INFO, "Schema downloaded to /work/api/api.example.com.graphql-schema.json"))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The schema download sends the request headers and cookies
  it("sends the Authorization header and the cookie with the schema request", function()
    open_http({
      "POST https://api.example.com/graphql",
      "Authorization: Bearer token-123",
      "Cookie: session=abc",
      "X-REQUEST-TYPE: GraphQL",
      "",
      "query Query { __typename }",
    }, "/work/api/requests.http")

    Graphql.download_schema()

    local cmd = sent[#sent]
    assert.is_true(has_header(cmd, "Authorization", "Bearer token-123"))
    assert.are.equal("session=abc", flag_value(cmd, "--cookie"))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: A schema download that cannot run reports why
  it("logs an error that the download failed when the GraphQL server does not answer", function()
    reply = { code = 7 }
    open_http(
      { "POST https://api.example.com/graphql", "X-REQUEST-TYPE: GraphQL", "", "query Query { __typename }" },
      "/work/api/requests.http"
    )

    Graphql.download_schema()

    assert.is_true(has_log(vim.log.levels.ERROR, "Failed to download GraphQL schema"))
    assert.is_true(has_log(vim.log.levels.ERROR, "Code: 7"))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: A schema download that cannot run reports why
  it("logs a warning that the cursor is not on a GraphQL request, and sends nothing", function()
    open_http({ "POST https://api.example.com/graphql", "", "query Query { __typename }" }, "/work/api/requests.http")

    Graphql.download_schema()

    assert.is_true(has_log(vim.log.levels.WARN, "Not a GraphQL request"))
    assert.are.equal(0, #sent)
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The Rg keymap downloads the schema in http and rest files
  it("downloads the schema when the Rg keymap runs in an http file", function()
    CONFIG.set { global_keymaps = true }
    KEYMAPS.setup_global_keymaps()
    local buf = open_http(
      { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" },
      "/work/api/requests.http"
    )
    ---@param m vim.api.keyset.get_keymap
    local map = vim.iter(vim.api.nvim_buf_get_keymap(buf, "n")):find(function(m)
      return m.desc == "Download GraphQL schema"
    end)

    map.callback()

    assert.are.equal(SCHEMA, D.files["/work/api/api.example.com.graphql-schema.json"])
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The Rg keymap downloads the schema in http and rest files
  it("downloads the schema when the Rg keymap runs in a rest file", function()
    CONFIG.set { global_keymaps = true }
    KEYMAPS.setup_global_keymaps()
    local buf = open_http(
      { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" },
      "/work/api/requests.rest"
    )
    vim.bo[buf].filetype = "rest"
    ---@param m vim.api.keyset.get_keymap
    local map = vim.iter(vim.api.nvim_buf_get_keymap(buf, "n")):find(function(m)
      return m.desc == "Download GraphQL schema"
    end)

    map.callback()

    assert.are.equal(SCHEMA, D.files["/work/api/api.example.com.graphql-schema.json"])
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: A schema download that gets an HTTP error page is reported as failed
  it("reports the download as failed, and logs no success, when the server answers with an HTTP error page", function()
    reply = { status = 500, body = ERROR_PAGE }
    open_http(
      { "POST https://api.example.com/graphql", "X-REQUEST-TYPE: GraphQL", "", "query Query { __typename }" },
      "/work/api/requests.http"
    )

    Graphql.download_schema()

    assert.is_true(has_log(vim.log.levels.ERROR, "Failed to download GraphQL schema"))
    assert.is_false(has_log(vim.log.levels.INFO, "Schema downloaded"))
  end)
end)
