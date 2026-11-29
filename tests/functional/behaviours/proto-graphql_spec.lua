-- Integration binding for proto-graphql.feature (contract C13). The request is a real buffer and a real request file;
-- its body goes to a real temp file that curl reads with --data-binary. curl is the stubbed process, so no network.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local kulala = require("kulala")

local h = require("test_helper")

local function has_header(cmd, name, value)
  for i, arg in ipairs(cmd) do
    local header_name, header_value = (cmd[i - 1] == "-H" and arg or ""):match("^([^:]+):%s*(.-)%s*$")
    if header_name == name and header_value == value then return true end
  end
  return false
end

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

-- The body that curl uploads: the real temp file named after --data-binary, without its @ sign.
local function uploaded(cmd)
  local path = arg_after(cmd, "--data-binary")
  return path and table.concat(vim.fn.readfile(path:sub(2)), "\n")
end

describe("GraphQL request bodies, integration", function()
  local curl, system, sent, dir

  before_each(function()
    h.delete_all_bufs()
    sent = nil
    dir = vim.fn.tempname() .. "-graphql"
    vim.fn.mkdir(dir, "p")
    curl = h.Curl.stub {
      ["*"] = { stats = '{ "response_code": 200 }', headers = "HTTP/1.1 200 OK\n\n", body = "{}" },
    }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        sent = sys.args.cmd
        curl.request(sys)
      end,
    })
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    vim.fn.delete(dir, "rf")
  end)

  -- Writes the request to a real file, opens it as a buffer and sends it through the real run.
  local function send(lines)
    local path = dir .. "/requests.http"
    vim.fn.writefile(lines, path)
    h.create_buf(lines, path)
    DB.set_current_buffer()
    kulala.run()
    vim.wait(3000, function()
      return sent ~= nil
    end, 10)
    return sent
  end

  -- @scenario specs/behaviours/proto-graphql.feature: A GRAPHQL request is sent as a POST with a JSON content type
  it("sends the GRAPHQL request to the server as a POST with a JSON content type", function()
    local cmd = send {
      "GRAPHQL https://api.example.com/graphql",
      "",
      "query Query { allFilms { films { title } } }",
    }

    assert.is_true(vim.tbl_contains(cmd, "POST"))
    assert.is_true(has_header(cmd, "Content-Type", "application/json"))
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: The query and the variables are sent in one JSON object
  it("uploads one JSON object with the query and the variables", function()
    local cmd = send {
      "GRAPHQL https://api.example.com/graphql",
      "",
      "query Person($id: ID) { person(personID: $id) { name } }",
      "",
      '{"id": 1}',
    }

    local json = vim.json.decode(uploaded(cmd))
    local keys = vim.tbl_keys(json)
    table.sort(keys)
    assert.are.same({ "query", "variables" }, keys)
    assert.are.equal("query Person($id: ID) { person(personID: $id) { name } }", vim.trim(json.query))
    assert.are.same({ id = 1 }, json.variables)
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A deprecated GraphQL marker still makes the request a GraphQL request
  it("uploads a JSON body with a query field when the X-REQUEST-TYPE header marks the request", function()
    local cmd = send {
      "POST https://api.example.com/graphql",
      "X-REQUEST-TYPE: GraphQL",
      "",
      "query Query { allFilms { films { title } } }",
    }

    assert.is_string(vim.json.decode(uploaded(cmd)).query)
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A deprecated GraphQL marker still makes the request a GraphQL request
  it("uploads a JSON body with a query field when the @graphql directive marks the request", function()
    local cmd = send {
      "# @graphql",
      "POST https://api.example.com/graphql",
      "",
      "query Query { allFilms { films { title } } }",
    }

    assert.is_string(vim.json.decode(uploaded(cmd)).query)
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: Comments after a hash sign are removed from the query text
  it("uploads the query without the comment after the hash sign", function()
    local cmd = send {
      "GRAPHQL https://api.example.com/graphql",
      "",
      "query Query {",
      "allFilms { # every film in the list",
      "films { title }",
      "}",
      "}",
    }

    local body = uploaded(cmd)
    assert.is_true(body:find("allFilms {", 1, true) ~= nil)
    assert.is_nil(body:find("every film in the list", 1, true))
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A body that starts with a brace is sent without JSON wrapping
  it("uploads a body that starts with a brace as written, with no query field", function()
    local text = "{ allFilms { films { title } } }"
    local cmd = send { "GRAPHQL https://api.example.com/graphql", "", text }

    assert.are.equal(text, uploaded(cmd))
    local ok, json = pcall(vim.json.decode, uploaded(cmd))
    assert.is_false(ok and type(json) == "table" and json.query ~= nil)
  end)
end)
