-- Integration binding for proto-graphql-schema.feature (contract C13). The request and schema files are real, in a
-- temp folder, and the keymap is a real key sequence in a real buffer. curl is the stubbed process: no network.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local KEYMAPS = require("kulala.config.keymaps")
local kulala = require("kulala")

local h = require("test_helper")

local SCHEMA = '{"data":{"__schema":{"types":[{"name":"Query"}]}}}'
local ERROR_PAGE = "<html><body>500 Internal Server Error</body></html>"

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function read(path)
  return vim.fn.filereadable(path) == 1 and table.concat(vim.fn.readfile(path), "\n") or nil
end

describe("GraphQL schema download, integration", function()
  local curl, system, sent, dir, output, saved_options

  before_each(function()
    h.delete_all_bufs()
    sent = nil
    dir = vim.fn.tempname() .. "-schema"
    vim.fn.mkdir(dir .. "/api", "p")
    curl = h.Curl.stub {
      ["*"] = { stats = '{ "response_code": 200 }', headers = "HTTP/1.1 200 OK\n\n", body = SCHEMA },
    }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        sent = sys.args.cmd
        curl.request(sys)
      end,
    })
    output = h.Output.stub()
    saved_options = CONFIG.options
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
  end)

  after_each(function()
    h.delete_all_bufs()
    output.reset()
    curl.reset()
    system.reset()
    CONFIG.options = saved_options
    DB.set_current_buffer()
    vim.fn.delete(dir, "rf")
  end)

  local function printed(fragment)
    return vim.iter(output.log):any(function(line)
      return tostring(line):find(fragment, 1, true) ~= nil
    end)
  end

  -- Writes the request to a real file, opens it as a buffer and runs the schema download on it.
  local function download(lines, path)
    vim.fn.writefile(lines, path)
    h.create_buf(lines, path)
    DB.set_current_buffer()
    kulala.download_graphql_schema()
    vim.wait(3000, function()
      return sent ~= nil or printed("Not a GraphQL request") or printed("Failed to download")
    end, 10)
  end

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The schema is saved under the host name next to the request file
  it("saves the schema in the folder of the request file, under the host name", function()
    local saved = dir .. "/api/api.example.com.graphql-schema.json"

    download(
      { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" },
      dir .. "/api/requests.http"
    )

    assert.are.equal(SCHEMA, read(saved))
    assert.is_true(printed("Schema downloaded to " .. saved))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The schema download sends the request headers and cookies
  it("sends the Authorization header and the cookie to the server", function()
    download({
      "POST https://api.example.com/graphql",
      "Authorization: Bearer token-123",
      "Cookie: session=abc",
      "X-REQUEST-TYPE: GraphQL",
      "",
      "query Query { __typename }",
    }, dir .. "/api/requests.http")

    ---@param arg string
    local authorization = vim.iter(sent):find(function(arg)
      return arg:match("^Authorization:%s*Bearer token%-123$") ~= nil
    end)
    assert.is_truthy(authorization)
    assert.are.equal("session=abc", arg_after(sent, "--cookie"))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: A schema download that cannot run reports why
  it("logs that the download failed when the GraphQL server does not answer", function()
    curl.stub { ["*"] = { code = 7 } }

    download(
      { "POST https://api.example.com/graphql", "X-REQUEST-TYPE: GraphQL", "", "query Query { __typename }" },
      dir .. "/api/requests.http"
    )

    assert.is_true(printed("Failed to download GraphQL schema"))
    assert.is_true(printed("Code: 7"))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: A schema download that cannot run reports why
  it("logs a warning that the cursor is not on a GraphQL request, and sends nothing", function()
    download({ "POST https://api.example.com/graphql", "", "query Query { __typename }" }, dir .. "/api/requests.http")

    assert.is_true(printed("Not a GraphQL request"))
    assert.is_nil(sent)
  end)

  -- Presses the leader key, R and g, in a real buffer of the given filetype, so the real keymap runs.
  local function press_rg(filetype, name)
    CONFIG.setup { global_keymaps = true, debug = true }
    KEYMAPS.setup_global_keymaps()
    local path = dir .. "/api/" .. name
    local lines = { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" }
    vim.fn.writefile(lines, path)
    local buf = h.create_buf(lines, path)
    vim.bo[buf].filetype = filetype
    DB.set_current_buffer()

    ---@param m vim.api.keyset.get_keymap
    local map = vim.iter(vim.api.nvim_buf_get_keymap(buf, "n")):find(function(m)
      return m.desc == "Download GraphQL schema"
    end)
    vim.api.nvim_feedkeys(map.lhs, "mx", false)
    vim.wait(3000, function()
      return sent ~= nil
    end, 10)
  end

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The Rg keymap downloads the schema in http and rest files
  it("downloads the schema when Rg is pressed in an http file", function()
    press_rg("http", "requests.http")

    assert.are.equal(SCHEMA, read(dir .. "/api/api.example.com.graphql-schema.json"))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The Rg keymap downloads the schema in http and rest files
  it("downloads the schema when Rg is pressed in a rest file", function()
    press_rg("rest", "requests.rest")

    assert.are.equal(SCHEMA, read(dir .. "/api/api.example.com.graphql-schema.json"))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: A schema download that gets an HTTP error page is reported as failed
  it("reports the download as failed and writes no page when the server answers with an HTTP error page", function()
    system.opts.on_call = function(sys)
      sent = sys.args.cmd
      if vim.tbl_contains(sent, "-f") then
        sys.code = 22 -- curl with --fail exits 22 on an HTTP error, and saves no page
        return
      end
      vim.fn.writefile({ ERROR_PAGE }, arg_after(sent, "-o"))
    end

    download(
      { "POST https://api.example.com/graphql", "X-REQUEST-TYPE: GraphQL", "", "query Query { __typename }" },
      dir .. "/api/requests.http"
    )

    assert.is_true(printed("Failed to download GraphQL schema"))
    assert.is_false(printed("Schema downloaded"))
    assert.is_nil(read(dir .. "/api/api.example.com.graphql-schema.json"))
  end)
end)
