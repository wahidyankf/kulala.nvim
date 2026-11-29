-- End-to-end examples for proto-graphql.feature. The request goes through the real curl to a loopback server, and each
-- test asserts the request the server received.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

describe("end-to-end: GraphQL request bodies", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    server, scratch = nil, nil
  end)

  local function graphql_server()
    server = P.provider {
      ["POST /graphql"] = {
        status = 200,
        headers = { ["Content-Type"] = "application/json" },
        body = '{"data":{}}',
      },
    }
    return server.url("/graphql")
  end

  -- @scenario specs/behaviours/proto-graphql.feature: A GRAPHQL request is sent as a POST with a JSON content type
  it("sends a GRAPHQL request as a POST with a JSON content type", function()
    local url = graphql_server()
    scratch = P.open_request { "GRAPHQL " .. url, "", "query Query { allFilms { films { title } } }" }

    P.run_current()

    assert.are.equal(1, #server.requests)
    assert.are.equal("POST", server.requests[1].method)
    assert.are.equal("application/json", server.requests[1].headers["content-type"])
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: The query and the variables are sent in one JSON object
  it("sends the query and the variables in one JSON object", function()
    local url = graphql_server()
    scratch = P.open_request {
      "GRAPHQL " .. url,
      "",
      "query Person($id: ID) { person(personID: $id) { name } }",
      '{"id": 1}',
    }

    P.run_current()

    local body = vim.json.decode(server.requests[1].body)
    assert.are.equal("query Person($id: ID) { person(personID: $id) { name } }", body.query)
    assert.are.same({ id = 1 }, body.variables)
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A deprecated GraphQL marker still makes the request a GraphQL request
  it("treats the X-REQUEST-TYPE: GraphQL header as a GraphQL request", function()
    local url = graphql_server()
    scratch = P.open_request {
      "POST " .. url,
      "X-REQUEST-TYPE: GraphQL",
      "",
      "query Query { allFilms { films { title } } }",
    }

    P.run_current()

    assert.is_not_nil(vim.json.decode(server.requests[1].body).query)
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A deprecated GraphQL marker still makes the request a GraphQL request
  it("treats the @graphql directive as a GraphQL request", function()
    local url = graphql_server()
    scratch = P.open_request {
      "# @graphql",
      "POST " .. url,
      "",
      "query Query { allFilms { films { title } } }",
    }

    P.run_current()

    assert.is_not_nil(vim.json.decode(server.requests[1].body).query)
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: Comments after a hash sign are removed from the query text
  it("removes the comment after a hash sign from the query text", function()
    local url = graphql_server()
    scratch = P.open_request {
      "GRAPHQL " .. url,
      "",
      "query Query {",
      "allFilms { # every film in the list",
      "films { title }",
      "}",
    }

    P.run_current()

    local query = vim.json.decode(server.requests[1].body).query
    assert.is_not_nil(query:find("allFilms {", 1, true))
    assert.is_nil(query:find("every film in the list", 1, true))
  end)

  -- @scenario specs/behaviours/proto-graphql.feature: A body that starts with a brace is sent without JSON wrapping
  it("sends a body that starts with a brace as written, without JSON wrapping", function()
    local url = graphql_server()
    scratch = P.open_request { "GRAPHQL " .. url, "", "{ allFilms { films { title } } }" }

    P.run_current()

    assert.are.equal("{ allFilms { films { title } } }", server.requests[1].body)
  end)
end)
