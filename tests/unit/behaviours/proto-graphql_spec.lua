-- Unit binding for proto-graphql.feature (contract C13). The request runs through the real parser and command queue;
-- curl is the doubles' curl, so the arguments it would receive are what the spec reads. No process, file or network.
local D = require("unit.behaviours.doubles")

local function has_pair(cmd, flag, value)
  for i, arg in ipairs(cmd) do
    if arg == flag and cmd[i + 1] == value then return true end
  end
  return false
end

-- curl gets each header as "Name:value", written by the parser with or without a space after the colon.
local function has_header(cmd, name, value)
  for i, arg in ipairs(cmd) do
    local header_name, header_value = (cmd[i - 1] == "-H" and arg or ""):match("^([^:]+):%s*(.-)%s*$")
    if header_name == name and header_value == value then return true end
  end
  return false
end

-- The body that the last sent command uploads, and its decoded JSON (nil when the body is not JSON).
local function sent_body(run)
  local body = D.body_of(run.sent[#run.sent])
  local ok, json = pcall(vim.json.decode, body or "")
  return body, ok and json or nil
end

describe("GraphQL request bodies", function()
  before_each(function()
    D.install()
    D.replies["*"] = { headers = "HTTP/1.1 200 OK\n\n", body = "{}", code = 0, stats = '{ "response_code": 200 }' }
  end)

  after_each(function()
    D.reset()
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A GRAPHQL request is sent as a POST with a JSON content type
  it("sends a GRAPHQL request as a POST with a Content-Type header of application/json", function()
    local run = D.run { "GRAPHQL https://api.example.com/graphql", "", "query Query { allFilms { films { title } } }" }

    local cmd = run.sent[#run.sent]
    assert.is_true(has_pair(cmd, "-X", "POST"))
    assert.is_true(has_header(cmd, "Content-Type", "application/json"))
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: The query and the variables are sent in one JSON object
  it("sends one JSON object with the query under query and the variables under variables", function()
    local run = D.run {
      "GRAPHQL https://api.example.com/graphql",
      "",
      "query Person($id: ID) { person(personID: $id) { name } }",
      "",
      '{"id": 1}',
    }

    local _, json = sent_body(run)
    assert(json)
    local keys = vim.tbl_keys(json)
    table.sort(keys)
    assert.are.same({ "query", "variables" }, keys)
    assert.are.equal("query Person($id: ID) { person(personID: $id) { name } }", vim.trim(json.query))
    assert.are.same({ id = 1 }, json.variables)
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A deprecated GraphQL marker still makes the request a GraphQL request
  it("sends a JSON body with a query field when the X-REQUEST-TYPE header marks the request", function()
    local run = D.run {
      "POST https://api.example.com/graphql",
      "X-REQUEST-TYPE: GraphQL",
      "",
      "query Query { allFilms { films { title } } }",
    }

    local _, json = sent_body(run)
    assert(json)
    assert.is_string(json.query)
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A deprecated GraphQL marker still makes the request a GraphQL request
  it("sends a JSON body with a query field when the @graphql directive marks the request", function()
    local run = D.run {
      "# @graphql",
      "POST https://api.example.com/graphql",
      "",
      "query Query { allFilms { films { title } } }",
    }

    local _, json = sent_body(run)
    assert(json)
    assert.is_string(json.query)
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: Comments after a hash sign are removed from the query text
  it("removes the comment after a hash sign from the query the server receives", function()
    local run = D.run {
      "GRAPHQL https://api.example.com/graphql",
      "",
      "query Query {",
      "allFilms { # every film in the list",
      "films { title }",
      "}",
      "}",
    }

    local body = sent_body(run)
    assert.is_true(body:find("allFilms {", 1, true) ~= nil)
    assert.is_nil(body:find("every film in the list", 1, true))
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A body that starts with a brace is sent without JSON wrapping
  it("sends a body that starts with a brace exactly as written, with no query field", function()
    local text = "{ allFilms { films { title } } }"
    local run = D.run { "GRAPHQL https://api.example.com/graphql", "", text }

    local body, json = sent_body(run)
    assert.are.equal(text, body)
    assert.is_nil(json)
  end)
end)
