-- Unit coverage for lua/kulala/graphql/init.lua: the schema download. The request comes from the parser, which is
-- replaced by a stub that returns a GraphQL request, the introspection query is an in-memory file, and the shell is a
-- double that records the command it is given.
local D = require("unit.behaviours.doubles")
local Fs = require("kulala.utils.fs")
local Graphql = require("kulala.graphql")
local Parser = require("kulala.parser.request")
local Shell = require("kulala.cmd.shell_utils")
local Std = require("unit.coverage.stdlib_doubles")

describe("GraphQL schema download", function()
  local snapshot

  before_each(function()
    D.install()
    snapshot = assert:snapshot()
  end)

  after_each(function()
    Std.restore()
    snapshot:revert()
    D.reset()
  end)

  it("sends the request with a JSON content type when the request has none", function()
    local introspection = Fs.get_plugin_path { "graphql", "introspection.graphql" }
    D.files[introspection] = "query IntrospectionQuery {\n  __schema { types { name } }\n}\n"
    stub(Parser, "parse", {
      url = "https://api.test/graphql",
      headers = { ["X-Request-Type"] = "GraphQL" },
    })
    local run = Std.replace(Shell, "run", spy.new(function() end))

    Graphql.download_schema()

    local cmd = run.calls[1].vals[1]
    assert.is_true(vim.tbl_contains(cmd, "Content-Type: application/json"), vim.inspect(cmd))
    assert.is_same("https://api.test/graphql", cmd[#cmd])
  end)
end)
