-- End-to-end examples for request bodies, files and form data. Each test sends the request with the real curl to a
-- server that this spec starts, and asserts the body and headers the server received. The GraphQL rows go through a
-- TLS terminator so that their host name stays https://api.example.com.
local helper = require("e2e.helper")
local kulala = require("kulala")
local support = require("e2e.http_support")

describe("end-to-end: HTTP request body and files", function()
  local server, scratch, fixture

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(fixture or server, scratch)
    server, scratch, fixture = nil, nil, nil
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Missing Content-Type is not inferred when infer_content_type is false
  it("sends a JSON body with no Content-Type header when infer_content_type is false", function()
    server = helper.start_server { ["POST /items"] = { status = 201, body = "" } }
    scratch = support.run_file(
      { "POST " .. server.url("/items"), "", '{"name": "kulala"}' },
      { infer_content_type = false }
    ).dir

    assert.are.equal(1, #server.requests)
    assert.is_nil(server.requests[1].headers["content-type"])
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: A body with no Content-Type header is sent without a Content-Type header
  it("sends the body with no Content-Type header when the request has none", function()
    server = helper.start_server { ["POST /items"] = { status = 201, body = "" } }
    scratch = support.run_file({ "POST " .. server.url("/items"), "", "hello world" }).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("POST", server.requests[1].method)
    assert.are.equal("hello world", server.requests[1].body)
    assert.is_nil(server.requests[1].headers["content-type"])
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: A less-than file reference sends the file as the body
  it("sends the content of payload.json as the body", function()
    server = helper.start_server { ["POST /up"] = { status = 201, body = "" } }
    local folder = support.scratch()
    vim.fn.writefile({ '{"id": 1}' }, folder .. "/payload.json")
    scratch = support.run_file({ "POST " .. server.url("/up"), "", "< ./payload.json" }, {}, folder).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal('{"id": 1}', vim.trim(server.requests[1].body))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: A less-than file reference sends the file as the body
  it("sends the text '< [file not found]' and the absolute path when the file is missing", function()
    server = helper.start_server { ["POST /up"] = { status = 201, body = "" } }
    local folder = support.scratch()
    scratch = support.run_file({ "POST " .. server.url("/up"), "", "< ./missing.json" }, {}, folder).dir

    assert.are.equal(1, #server.requests)
    local body = server.requests[1].body
    assert.is_not_nil(body:find("< [file not found]", 1, true))
    assert.is_not_nil(body:find(folder .. "/missing.json", 1, true))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Variables inside an included JSON file are replaced
  it("replaces the userName variable inside the included data.json", function()
    server = helper.start_server { ["POST /data"] = { status = 201, body = "" } }
    local folder = support.scratch()
    vim.fn.writefile({ '{"user": "{{userName}}"}' }, folder .. "/data.json")
    scratch = support.run_file({
      "@userName = ada",
      "",
      "POST " .. server.url("/data"),
      "",
      "< ./data.json",
    }, {}, folder).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal('{"user": "ada"}', vim.trim(server.requests[1].body))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Relative paths in file references and run lines start from the .http folder
  it("reads payload.json from the folder of the .http file", function()
    server = helper.start_server { ["POST /up"] = { status = 201, body = "" } }
    local folder = support.scratch()
    vim.fn.writefile({ '{"id": 2}' }, folder .. "/payload.json")
    scratch = support.run_file({ "POST " .. server.url("/up"), "", "< ./payload.json" }, {}, folder).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal('{"id": 2}', vim.trim(server.requests[1].body))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Relative paths in file references and run lines start from the .http folder
  it("runs the requests of other.http, found next to the .http file, through a run line", function()
    server = helper.start_server {
      ["GET /other"] = { status = 200, body = "other" },
      ["GET /main"] = { status = 200, body = "main" },
    }
    local folder = support.scratch()
    vim.fn.writefile({ "GET " .. server.url("/other") }, folder .. "/other.http")
    scratch = folder
    support.open_named({ "run ./other.http", "", "GET " .. server.url("/main") }, "request.http", folder)

    local before = #require("kulala.db").global_data.responses
    kulala.run_all()
    helper.wait_for("both requests to reach the server", function()
      return #server.requests >= 2
    end)
    helper.wait_for_response(before)

    local targets = vim.tbl_map(function(request)
      return request.target
    end, server.requests)
    assert.is_true(vim.tbl_contains(targets, "/other"))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Form lines are joined into one urlencoded body
  it("joins the form lines into the body name=kulala&lang=lua", function()
    server = helper.start_server { ["POST /form"] = { status = 200, body = "" } }
    scratch = support.run_file({
      "POST " .. server.url("/form"),
      "Content-Type: application/x-www-form-urlencoded",
      "",
      "name=kulala&",
      "lang=lua",
    }).dir

    assert.are.equal(1, #server.requests)
    assert.are.equal("name=kulala&lang=lua", server.requests[1].body)
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: A multipart body is sent with CRLF line endings
  it("sends a multipart body whose line breaks are all CRLF", function()
    server = helper.start_server { ["POST /upload"] = { status = 200, body = "" } }
    scratch = support.run_file({
      "POST " .. server.url("/upload"),
      "Content-Type: multipart/form-data; boundary=XX",
      "",
      "--XX",
      'Content-Disposition: form-data; name="title"',
      "",
      "hello",
      "--XX--",
    }).dir

    assert.are.equal(1, #server.requests)
    local body = server.requests[1].body
    assert.is_not_nil(body:find('name="title"', 1, true))
    -- Every line break is CRLF: splitting on CRLF leaves no bare LF behind.
    assert.is_nil(body:gsub("\r\n", ""):find("\n", 1, true))
    assert.is_not_nil(body:find("\r\n", 1, true))
  end)

  for _, form in ipairs {
    { label = "that uses the GRAPHQL method", head = "GRAPHQL" },
    {
      label = "that is a POST with the header X-Request-Type: GraphQL",
      head = "POST",
      header = "X-Request-Type: GraphQL",
    },
  } do
    -- @scenario specs/behaviours/http-body-and-files.feature: GraphQL requests send the query and variables as JSON
    it("sends a GraphQL request " .. form.label .. " as JSON with the query and the variables", function()
      fixture = support.https_fixture({ ["POST /graphql"] = { status = 200, body = "ok" } }, { "api.example.com" })
      server = fixture.server
      local lines = { form.head .. " https://api.example.com/graphql" }
      if form.header then table.insert(lines, form.header) end
      vim.list_extend(lines, { "", "query { user { name } }", "", '{"id": 3}' })
      scratch = support.run_file(lines, fixture.opts).dir

      assert.are.equal(1, #server.requests)
      assert.are.equal("POST", server.requests[1].method)
      local sent = vim.json.decode(server.requests[1].body)
      assert.are.equal("query { user { name } }", vim.trim(sent.query))
      assert.are.equal(3, sent.variables.id)
    end)
  end
end)
