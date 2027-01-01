-- End-to-end examples for proto-graphql-schema.feature. The schema download runs the real curl. Its URL names a host
-- name, so the test routes that name to a loopback TLS proxy through a curl configuration file in CURL_HOME, the way a
-- user's curl would resolve it. Each test asserts the file written and the request the server received.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

describe("end-to-end: GraphQL schema download", function()
  local server, tls, scratch, curl_home
  local SCHEMA_QUERY_MARK = "__schema"

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    P.restore_prints()
    helper.finish(server, scratch)
    if tls then tls.stop() end
    if curl_home then vim.fn.delete(curl_home, "rf") end
    vim.env.CURL_HOME = nil
    server, tls, scratch, curl_home = nil, nil, nil, nil
  end)

  ---Routes the host name api.example.com to the TLS proxy with curl's own configuration, read from CURL_HOME.
  local function route_host_to(port)
    curl_home = P.new_dir()
    P.write(curl_home .. "/.curlrc", "insecure\nconnect-to = api.example.com:443:127.0.0.1:" .. port .. "\n")
    vim.env.CURL_HOME = curl_home
  end

  ---Waits until the plugin has printed the text. A process-exit callback logs with io.write, which :messages does not show.
  local function wait_printed(output, text)
    helper.wait_for("the output: " .. text, function()
      return table.concat(output, "\n"):find(text, 1, true) ~= nil
    end, 10000)
  end

  local function schema_file(name)
    return scratch .. "/" .. name
  end

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The schema is saved under the host name next to the request file
  it("saves the schema under the host name next to the request file", function()
    server = P.provider {
      ["POST /graphql"] = {
        status = 200,
        headers = { ["Content-Type"] = "application/json" },
        body = '{"data":{"__schema":{}}}',
      },
    }
    tls = helper.start_tls(server, { "api.example.com" })
    route_host_to(tls.port)
    local output = P.record_output()
    scratch = P.open_request { "GRAPHQL https://api.example.com/graphql", "", "query Query { __typename }" }

    require("kulala").download_graphql_schema()
    helper.wait_for("the schema file", function()
      return P.read(schema_file("api.example.com.graphql-schema.json")) ~= nil
    end)

    assert.are.equal('{"data":{"__schema":{}}}', P.read(schema_file("api.example.com.graphql-schema.json")))
    wait_printed(output, "Schema downloaded to " .. scratch)
    assert.is_not_nil(server.requests[1].body:find(SCHEMA_QUERY_MARK, 1, true))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The schema download sends the request headers and cookies
  it("sends the request headers and cookie with the schema download", function()
    server = P.provider { ["POST /graphql"] = { status = 200, body = "{}" } }
    scratch = P.open_request {
      "GRAPHQL " .. server.url("/graphql"),
      "Authorization: Bearer token-123",
      "Cookie: session=abc",
      "",
      "query Query { __typename }",
    }

    require("kulala").download_graphql_schema()
    helper.wait_for("the schema request", function()
      return #server.requests == 1
    end)

    assert.are.equal("Bearer token-123", server.requests[1].headers.authorization)
    assert.are.equal("session=abc", server.requests[1].headers.cookie)
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: A schema download that cannot run reports why
  it("logs that the download failed when the server does not answer", function()
    local port = P.free_port()
    local output = P.record_output()
    scratch = P.open_request { "GRAPHQL http://127.0.0.1:" .. port .. "/graphql", "", "query Query { __typename }" }

    require("kulala").download_graphql_schema()
    wait_printed(output, "Failed to download GraphQL schema")

    assert.is_nil(P.read(schema_file("127.0.0.1:" .. port .. ".graphql-schema.json")))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: A schema download that cannot run reports why
  it("logs a warning when the cursor is on a request that is not GraphQL", function()
    local output = P.record_output()
    scratch = P.open_request { "GET http://127.0.0.1:1/users" }

    require("kulala").download_graphql_schema()
    wait_printed(output, "Not a GraphQL request")
  end)

  ---Presses the keymap of the schema download in a buffer of the given filetype, as the user does with the leader key.
  local function press_rg(filetype, port)
    scratch = P.new_dir()
    local path = scratch .. "/request." .. filetype
    P.write(path, "GRAPHQL http://127.0.0.1:" .. port .. "/graphql\n\nquery Query { __typename }\n")
    vim.cmd.edit(vim.fn.fnameescape(path))
    vim.bo.filetype = filetype

    ---@param m vim.api.keyset.get_keymap
    local map = vim.iter(vim.api.nvim_buf_get_keymap(0, "n")):find(function(m)
      return m.desc == "Download GraphQL schema"
    end)
    assert.is_not_nil(map, "the buffer has no Download GraphQL schema keymap")
    vim.api.nvim_feedkeys(map.lhs, "mx", false)
  end

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The Rg keymap downloads the schema in http and rest files
  it("downloads the schema when the Rg keymap is pressed in an http file", function()
    server = P.provider { ["POST /graphql"] = { status = 200, body = '{"data":{}}' } }
    helper.fresh_state { global_keymaps = true }
    press_rg("http", server.port)

    helper.wait_for("the schema request", function()
      return #server.requests == 1
    end)
    assert.is_not_nil(server.requests[1].body:find(SCHEMA_QUERY_MARK, 1, true))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: The Rg keymap downloads the schema in http and rest files
  it("downloads the schema when the Rg keymap is pressed in a rest file", function()
    server = P.provider { ["POST /graphql"] = { status = 200, body = '{"data":{}}' } }
    helper.fresh_state { global_keymaps = true }
    press_rg("rest", server.port)

    helper.wait_for("the schema request", function()
      return #server.requests == 1
    end)
    assert.is_not_nil(server.requests[1].body:find(SCHEMA_QUERY_MARK, 1, true))
  end)

  -- @scenario specs/behaviours/proto-graphql-schema.feature: A schema download that gets an HTTP error page is reported as failed
  it("reports a failed download and no success when the server answers with an HTTP error page", function()
    server = P.provider {
      ["POST /graphql"] = {
        status = 500,
        headers = { ["Content-Type"] = "text/html" },
        body = "<html>Server error</html>",
      },
    }
    local output = P.record_output()
    scratch = P.open_request { "GRAPHQL " .. server.url("/graphql"), "", "query Query { __typename }" }

    require("kulala").download_graphql_schema()
    wait_printed(output, "Failed to download GraphQL schema: curl -s -f -o " .. scratch)

    assert.is_nil(table.concat(output, "\n"):find("Schema downloaded to " .. scratch, 1, true))
  end)
end)
