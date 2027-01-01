-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT_PARSER = require("kulala.parser.document")
local FS = require("kulala.utils.fs")
local h = require("test_helper")
local parser = require("kulala.parser.request")

-- Real files and a real buffer: each .http file is written to a temp folder and opened, so relative paths, body temp
-- files and the environment file are read from disk as they are for a user. No network: curl is never started.

local function read_bytes(path)
  return table.concat(vim.fn.readfile(path, "b"), "\n")
end

local function has_content_type(request)
  for i, arg in ipairs(request.cmd) do
    -- an empty value ("Content-Type:") is how the request turns off curl's own Content-Type, so it sends none
    if arg == "-H" and request.cmd[i + 1]:lower():find("^content%-type:%s*%S") then return true end
  end
  return false
end

local function body_of(request)
  return request.body_temp_file ~= "" and read_bytes(request.body_temp_file) or nil
end

describe("HTTP request body and files (integration)", function()
  local dir, restore

  local function open_http(name, lines)
    local path = dir .. "/" .. name
    vim.fn.writefile(lines, path)
    vim.cmd.edit(path)
    return path
  end

  local function set_option(key, value)
    table.insert(restore, { key = key, value = CONFIG.options[key] })
    CONFIG.options[key] = value
  end

  before_each(function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    restore = {}
    DB.data = nil
  end)

  after_each(function()
    for i = #restore, 1, -1 do
      CONFIG.options[restore[i].key] = restore[i].value
    end
    vim.g.kulala_selected_env = nil
    DB.data = nil
    h.delete_all_bufs()
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Missing Content-Type is not inferred when infer_content_type is false
  it("sends no Content-Type header for a JSON body when inference is off", function()
    set_option("infer_content_type", false)
    open_http("req.http", { "POST https://api.example.com/users", "", '{"name": "kulala"}' })

    local request = parser.parse()

    assert.is_truthy(request)
    assert.is_false(has_content_type(request))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: A body with no Content-Type header is sent without a Content-Type header
  it("sends the body with no Content-Type header when the request has none", function()
    open_http("req.http", { "POST https://api.example.com/echo", "", "hello world" })

    local request = assert(parser.parse())

    assert.is_truthy(request)
    assert.is_true(vim.tbl_contains(request.cmd, "--data-binary"))
    assert.is_false(has_content_type(request))
    assert.are.equal("hello world", body_of(request))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Text after one blank line is sent as the request body
  it("sends the text after one blank line as the body", function()
    open_http("req.http", {
      "POST https://api.example.com/users",
      "Content-Type: application/json",
      "",
      '{"name": "kulala"}',
    })

    local request = parser.parse()

    assert.is_same('{"name": "kulala"}', body_of(request))
  end)

  for _, row in ipairs { { name = "payload.json", present = true }, { name = "missing.json", present = false } } do
    -- @scenario specs/behaviours/http-body-and-files.feature: A less-than file reference sends the file as the body
    it("handles < ./" .. row.name .. " when the file is " .. (row.present and "present" or "absent"), function()
      if row.present then FS.write_file(dir .. "/" .. row.name, '{"id": 1}') end
      open_http("req.http", {
        "POST https://api.example.com/items",
        "Content-Type: application/json",
        "",
        "< ./" .. row.name,
      })

      local request = parser.parse()
      local body = body_of(request)

      assert.is_truthy(body)
      if row.present then
        assert.is_same('{"id": 1}', body)
      else
        assert.is_same("< [file not found] " .. dir .. "/missing.json", body)
      end
    end)
  end

  -- @scenario specs/behaviours/http-body-and-files.feature: Variables inside an included JSON file are replaced
  it("replaces the variables inside an included JSON file", function()
    FS.write_file(dir .. "/data.json", '{"user": "{{userName}}"}')
    open_http("req.http", {
      "@userName=ada",
      "POST https://api.example.com/items",
      "Content-Type: application/json",
      "",
      "< ./data.json",
    })

    local request = parser.parse()

    assert.is_same('{"user": "ada"}', body_of(request))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Relative paths in file references and run lines start from the .http folder
  it("resolves a file reference from the .http folder", function()
    FS.write_file(dir .. "/payload.json", '{"id": 2}')
    open_http("req.http", {
      "POST https://api.example.com/items",
      "Content-Type: application/json",
      "",
      "< ./payload.json",
    })

    local request = parser.parse()

    assert.is_same('{"id": 2}', body_of(request))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Relative paths in file references and run lines start from the .http folder
  it("runs the requests of a run line that names a file in the .http folder", function()
    FS.write_file(dir .. "/other.http", "GET https://api.example.com/other")
    open_http("req.http", { "run ./other.http", "", "POST https://api.example.com/first" })

    local requests = assert(DOCUMENT_PARSER.get_document())
    local expanded = DOCUMENT_PARSER.get_request_at(requests)
    local urls = vim.tbl_map(function(item)
      return item.url
    end, expanded)

    assert.is_true(vim.tbl_contains(urls, "https://api.example.com/other"))
    assert.is_true(vim.tbl_contains(urls, "https://api.example.com/first"))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: Form lines are joined into one urlencoded body
  it("joins the form lines into one urlencoded body", function()
    open_http("req.http", {
      "POST https://api.example.com/login",
      "Content-Type: application/x-www-form-urlencoded",
      "",
      "name=kulala&",
      "lang=lua",
    })

    local request = parser.parse()

    assert.is_same("name=kulala&lang=lua", body_of(request))
  end)

  -- @scenario specs/behaviours/http-body-and-files.feature: A multipart body is sent with CRLF line endings
  it("sends the multipart body with CRLF line endings", function()
    open_http("req.http", {
      "POST https://api.example.com/upload",
      "Content-Type: multipart/form-data; boundary=XYZ",
      "",
      "--XYZ",
      'Content-Disposition: form-data; name="title"',
      "",
      "hello",
      "--XYZ--",
    })

    local body = assert(body_of(parser.parse()))

    assert.is_nil(body:find("[^\r]\n"))
    assert.is_truthy(body:find("hello\r\n", 1, true))
  end)

  for _, row in ipairs {
    { method = "GRAPHQL https://api.example.com/graphql", header = nil },
    { method = "POST https://api.example.com/graphql", header = "X-Request-Type: GraphQL" },
  } do
    -- @scenario specs/behaviours/http-body-and-files.feature: GraphQL requests send the query and variables as JSON
    it("sends the query and variables as JSON for " .. row.method, function()
      local lines = { row.method }
      if row.header then table.insert(lines, row.header) end
      vim.list_extend(lines, { "", "query { user { name } }", "", '{"id": 3}' })
      open_http("req.http", lines)

      local request = parser.parse()
      local decoded = vim.json.decode((assert(body_of(request))))

      assert.is_same("query { user { name } }", vim.trim(decoded.query))
      assert.is_same({ id = 3 }, decoded.variables)
    end)
  end
end)
