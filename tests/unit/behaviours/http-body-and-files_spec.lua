-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local DOCUMENT_PARSER = require("kulala.parser.document")
local ENV_PARSER = require("kulala.parser.env")
local FS = require("kulala.utils.fs")
local REQUEST_PARSER = require("kulala.parser.request")

-- Hermetic: the file system is an in-memory table behind the fs.lua wrappers, the environment is a table, and the
-- messages the user sees are captured from vim.print. The real parser and request code run unchanged.
local ROOT_FILE = "/work/api/req.http"

local function doc(...)
  return table.concat({ ... }, "\n")
end

describe("HTTP request body and files", function()
  local snapshot, files, shown, env_vars, temp_count, saved_infer

  local function new_temp(content)
    temp_count = temp_count + 1
    local path = "/unit/tmp/unit-temp-" .. temp_count
    files[path] = content or ""
    return path
  end

  local function handle_for(path)
    return {
      path = path,
      write = function(self, chunk)
        files[self.path] = (files[self.path] or "") .. chunk
        return self
      end,
      close = function()
        return true
      end,
    }
  end

  before_each(function()
    snapshot = assert:snapshot()
    files, shown, env_vars, temp_count = {}, {}, {}, 0
    saved_infer = CONFIG.options.infer_content_type
    DB.data = nil

    stub(vim, "print", function(message)
      table.insert(shown, message)
    end)
    stub(ENV_PARSER, "get_env", function()
      return vim.deepcopy(env_vars)
    end)
    stub(FS, "read_file", function(path)
      return files[path]
    end)
    stub(FS, "file_exists", function(path)
      return files[path] ~= nil
    end)
    stub(FS, "write_file", function(path, content)
      files[path] = content
      return true
    end)
    stub(FS, "get_temp_file", new_temp)
    stub(FS, "get_binary_temp_file", new_temp)
    stub(FS, "open_handle", handle_for)
    stub(FS, "include_file", function(handle, path)
      if files[path] == nil then return nil end
      handle:write(files[path])
      return true
    end)
  end)

  after_each(function()
    CONFIG.options.infer_content_type = saved_infer
    DB.data = nil
    snapshot:revert()
  end)

  local function parse(text, path)
    local requests = DOCUMENT_PARSER.get_document(vim.split(text, "\n"), path or ROOT_FILE)
    return (assert(REQUEST_PARSER.parse(requests)))
  end

  local function sent_headers(request)
    local headers = {}
    for i, arg in ipairs(request.cmd) do
      if arg == "-H" then table.insert(headers, request.cmd[i + 1]) end
    end
    return headers
  end

  local function has_content_type(request)
    -- an empty value ("Content-Type:") is how the request turns off curl's own Content-Type, so it sends none
    ---@param header string
    return vim.iter(sent_headers(request)):any(function(header)
      return header:lower():find("^content%-type:%s*%S") ~= nil
    end)
  end

  local function body_file(request)
    return request.body_temp_file ~= "" and files[request.body_temp_file] or nil
  end

  describe("request body", function()
    -- @scenario specs/behaviours/http-body-and-files.feature: Missing Content-Type is not inferred when infer_content_type is false
    it("sends no Content-Type header for a JSON body when inference is off", function()
      CONFIG.options.infer_content_type = false

      local request = parse(doc("POST https://api.example.com/users", "", '{"name": "kulala"}'))

      assert.is_truthy(request)
      assert.is_false(has_content_type(request))
      assert.is_nil(request.headers["Content-Type"])
    end)

    -- @scenario specs/behaviours/http-body-and-files.feature: A body with no Content-Type header is sent without a Content-Type header
    it("sends the body with no Content-Type header when the request has none", function()
      local request = parse(doc("POST https://api.example.com/echo", "", "hello world"))

      assert.is_truthy(request)
      assert.is_true(vim.tbl_contains(request.cmd, "--data-binary"))
      assert.is_false(has_content_type(request))
      assert.is_same("hello world", body_file(request))
    end)

    -- @scenario specs/behaviours/http-body-and-files.feature: Text after one blank line is sent as the request body
    it("sends the text after one blank line as the body", function()
      local request =
        parse(doc("POST https://api.example.com/users", "Content-Type: application/json", "", '{"name": "kulala"}'))

      assert.is_same('{"name": "kulala"}', request.body)
      assert.is_true(vim.tbl_contains(request.cmd, "--data-binary"))
      assert.is_same('{"name": "kulala"}', body_file(request))
    end)

    for _, row in ipairs {
      { name = "payload.json", content = '{"id": 1}', expected = '{"id": 1}' },
    } do
      -- @scenario specs/behaviours/http-body-and-files.feature: A less-than file reference sends the file as the body
      it("sends " .. row.name .. " as the body when the file is present", function()
        files["/work/api/" .. row.name] = row.content

        local request =
          parse(doc("POST https://api.example.com/items", "Content-Type: application/json", "", "< ./" .. row.name))

        assert.is_same(row.expected, body_file(request))
      end)
    end

    -- @scenario specs/behaviours/http-body-and-files.feature: A less-than file reference sends the file as the body
    it("does not send file content when the referenced file is absent", function()
      local request =
        parse(doc("POST https://api.example.com/items", "Content-Type: application/json", "", "< ./missing.json"))

      assert.is_same("< [file not found] /work/api/missing.json", body_file(request))
      assert.is_true(#shown > 0)
    end)

    -- @scenario specs/behaviours/http-body-and-files.feature: Variables inside an included JSON file are replaced
    it("replaces variables inside an included JSON file", function()
      files["/work/api/data.json"] = '{"user": "{{userName}}"}'
      env_vars.userName = "ada"

      local request =
        parse(doc("POST https://api.example.com/items", "Content-Type: application/json", "", "< ./data.json"))

      assert.is_same('{"user": "ada"}', body_file(request))
    end)

    for _, row in ipairs {
      { setup = 'a POST request whose body is "< ./payload.json"', id = 2 },
    } do
      -- @scenario specs/behaviours/http-body-and-files.feature: Relative paths in file references and run lines start from the .http folder
      it("resolves a file reference from the .http folder: " .. row.setup, function()
        files["/work/api/payload.json"] = '{"id": 2}'

        local request =
          parse(doc("POST https://api.example.com/items", "Content-Type: application/json", "", "< ./payload.json"))

        assert.is_same('{"id": 2}', body_file(request))
      end)
    end

    -- @scenario specs/behaviours/http-body-and-files.feature: Relative paths in file references and run lines start from the .http folder
    it("runs the requests of a run line that names a file in the .http folder", function()
      files["/work/api/other.http"] = "GET https://api.example.com/other"

      local requests = DOCUMENT_PARSER.get_document(
        vim.split(doc("run ./other.http", "", "POST https://api.example.com/first"), "\n"),
        ROOT_FILE
      )
      local expanded = DOCUMENT_PARSER.get_request_at((assert(requests)))
      local urls = vim.tbl_map(function(item)
        return item.url
      end, expanded)

      assert.is_true(vim.tbl_contains(urls, "https://api.example.com/other"))
      assert.is_true(vim.tbl_contains(urls, "https://api.example.com/first"))
    end)

    -- @scenario specs/behaviours/http-body-and-files.feature: Form lines are joined into one urlencoded body
    it("joins the form lines into one urlencoded body", function()
      local request = parse(
        doc(
          "POST https://api.example.com/login",
          "Content-Type: application/x-www-form-urlencoded",
          "",
          "name=kulala&",
          "lang=lua"
        )
      )

      assert.is_same("name=kulala&lang=lua", body_file(request))
    end)

    -- @scenario specs/behaviours/http-body-and-files.feature: A multipart body is sent with CRLF line endings
    it("sends every line of a multipart body with CRLF line endings", function()
      local request = parse(
        doc(
          "POST https://api.example.com/upload",
          "Content-Type: multipart/form-data; boundary=XYZ",
          "",
          "--XYZ",
          'Content-Disposition: form-data; name="title"',
          "",
          "hello",
          "--XYZ--"
        )
      )

      local sent = assert(body_file(request))
      assert.is_truthy(sent)
      assert.is_nil(sent:find("[^\r]\n"))
      assert.is_true(sent:find("hello\r\n", 1, true) ~= nil)
    end)

    for _, row in ipairs {
      { form = "GRAPHQL https://api.example.com/graphql", header = nil },
      { form = "POST https://api.example.com/graphql", header = "X-Request-Type: GraphQL" },
    } do
      -- @scenario specs/behaviours/http-body-and-files.feature: GraphQL requests send the query and variables as JSON
      it("sends a JSON body with the query and variables for " .. row.form, function()
        local lines = { row.form }
        if row.header then table.insert(lines, row.header) end
        vim.list_extend(lines, { "", "query { user { name } }", "", '{"id": 3}' })

        local request = parse(table.concat(lines, "\n"))
        local decoded = vim.json.decode((assert(body_file(request))))

        assert.is_same("POST", request.method)
        assert.is_same("application/json", request.headers["Content-Type"])
        -- A shorthand "{ ... }" query cannot be written as a body line; the documented form names the query.
        assert.is_same("query { user { name } }", vim.trim(decoded.query))
        assert.is_same({ id = 3 }, decoded.variables)
      end)
    end
  end)
end)
