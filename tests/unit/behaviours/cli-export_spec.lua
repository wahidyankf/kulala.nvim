-- Each @scenario line keeps its scenario name verbatim, which can pass 120 columns: no line-length check here.
-- Unit binding of the export scenarios (specs/behaviours/cli-export.feature). The export runs through the real CLI entry
-- point and the real export module; the file system, the directory listing, the formatter process and the output are
-- doubles (see tests/unit/behaviours/cli_doubles.lua and doubles.lua). The collection is read back from the file the
-- export wrote, so each assertion is on what a user imports.

local D = require("unit.behaviours.doubles")
local Db = require("kulala.db")
local Fmt = require("kulala.formatter.fmt")
local Fs = require("kulala.utils.fs")
local X = require("unit.behaviours.cli_doubles")
local replace = require("test_helper.replace").replace

-- Captured before any test replaces it: the export writes its collection through this real function.
local real_write_json = Fs.write_json

local function http(...)
  return table.concat({ ... }, "\n")
end

-- Whether a path is a folder: some in-memory file lies under it.
local function is_dir(path)
  for file in pairs(D.files) do
    if file:sub(1, #path + 1) == path .. "/" then return true end
  end
  return false
end

-- The listing of a folder, as libuv gives it to vim.fs.find: the names directly under it, sorted, typed file or directory.
local function open_dir(path)
  if not is_dir(path) then return nil end
  local types = {}
  for file in pairs(D.files) do
    if file:sub(1, #path + 1) == path .. "/" then
      local name, below = file:sub(#path + 2):match("^([^/]+)(.*)$")
      types[name] = below ~= "" and "directory" or "file"
    end
  end
  local names = vim.tbl_keys(types)
  table.sort(names)
  return { names = names, types = types, next = 1 }
end

-- The collection that a run wrote, read back as a user reads it when importing.
local function written(path)
  assert.is_truthy(D.files[path], "no collection was written to " .. path)
  return vim.json.decode(D.files[path])
end

-- The text of a script event: its inline lines or its file content.
local function script_text(event)
  local exec = event.script.exec
  return type(exec) == "table" and table.concat(exec, "\n") or exec
end

-- The formatter process (kulala-fmt): it answers each call with the result given here, and records the command.
local fmt_calls = {}
local function fmt_process(answer)
  rawset(vim, "system", function(cmd, _, on_exit)
    table.insert(fmt_calls, cmd)
    local system = { code = answer.code or 0, stdout = answer.stdout or "", stderr = answer.stderr or "", signal = 0 }
    if answer.write then answer.write() end
    if on_exit then on_exit(system) end
    return {
      wait = function()
        return system
      end,
    }
  end)
end

local function shown()
  return table.concat(D.messages, "\n")
end

describe("cli-export", function()
  local saved_version, saved_ignore, saved_node_abi

  before_each(function()
    D.install()
    X.install()
    D.cur_dir = "/unit/p"
    saved_ignore = vim.o.eventignore

    -- The export writes its JSON through the real writer. The formatter is an external jq process, which this machine
    -- does not have in the unit run, so the writer keeps the compact text that it encodes.
    Fs.write_json = real_write_json
    rawset(vim.fn, "isdirectory", function(path)
      return is_dir(path) and 1 or 0
    end)
    rawset(vim.fn, "executable", function(name)
      return name == "jq" and 0 or 1
    end)
    rawset(vim.uv, "fs_scandir", open_dir)
    rawset(vim.uv, "fs_scandir_next", function(handle)
      if not handle or handle.next > #handle.names then return nil end
      local name = handle.names[handle.next]
      handle.next = handle.next + 1
      return name, handle.types[name]
    end)

    D.formatter_build_current('{ "version": "1.0.0" }')
    saved_version = Db.settings.fmt_build_ver_local
    saved_node_abi = Fmt.node_abi
    replace(Fmt, "node_abi", function()
      return "131"
    end)
    Db.settings.fmt_build_ver_local = Fmt.build_identity()
    fmt_calls = {}
  end)

  after_each(function()
    vim.o.eventignore = saved_ignore
    Fmt.node_abi = saved_node_abi
    Db.settings.fmt_build_ver_local = saved_version
    Fs.write_json = real_write_json
    X.reset()
    D.reset()
  end)

  -- @scenario specs/behaviours/cli-export.feature: The export command writes a JSON collection beside a file or inside a folder
  it("writes the collection beside a file and inside a folder", function()
    local rows = {
      { input = "/unit/work/requests.http", written = "/unit/work/requests.json" },
      { input = "/unit/work", written = "/unit/work/work.json" },
    }

    for _, row in ipairs(rows) do
      D.files["/unit/work/requests.http"] = http("### One", "GET https://api.test/one")
      X.run { "export", row.input }

      assert.is_truthy(D.files[row.written], row.input)
      D.files[row.written] = nil
    end
  end)

  -- @scenario specs/behaviours/cli-export.feature: A folder export collects top-level .http and .rest files and reads at most 1000
  it("collects the top-level .http and .rest files of a folder and reads at most 1000 files", function()
    D.files["/unit/api/a.http"] = http("### A", "GET https://api.test/a")
    D.files["/unit/api/b.rest"] = http("### B", "GET https://api.test/b")
    D.files["/unit/api/nested/c.http"] = http("### C", "GET https://api.test/c")

    X.run { "export", "/unit/api" }

    local urls = vim.tbl_map(
      ---@param group kulala.test.PostmanGroup
      function(group)
        return group.item[1].request.url.raw
      end,
      written("/unit/api/api.json").item
    )
    table.sort(urls)

    assert.is_same({ "https://api.test/a", "https://api.test/b" }, urls)

    for i = 1, 1001 do
      D.files[("/unit/many/request_%04d.http"):format(i)] = http("### R", "GET https://api.test/many")
    end

    X.run { "export", "/unit/many" }

    assert.is_same(1000, #written("/unit/many/many.json").item)
  end)

  -- @scenario specs/behaviours/cli-export.feature: The exported JSON is written as one compact line
  it("writes the exported JSON as one line of valid JSON", function()
    D.files["/unit/p/requests.http"] = http("### One", "GET https://api.test/one")

    X.run { "export", "/unit/p/requests.http" }

    local text = D.files["/unit/p/requests.json"]
    assert.is_nil(text:find("\n", 1, true))
    assert.is_truthy(vim.json.decode(text).item)
  end)

  -- @scenario specs/behaviours/cli-export.feature: A path that does not exist is named in a message
  it("names a path that does not exist in a Folder/File not found message", function()
    local run = X.run { "export", "/unit/p/missing.http" }

    assert.has_string(shown() .. run.out, "Folder/File not found: /unit/p/missing.http")
    assert.is_nil(D.files["/unit/p/missing.json"])
  end)

  -- @scenario specs/behaviours/cli-export.feature: After a successful export the output names the written collection
  it("names the written collection after a successful export", function()
    D.files["/unit/p/requests.http"] = http("### One", "GET https://api.test/one")

    X.run { "export", "/unit/p/requests.http" }

    assert.has_string(shown(), "Exported collection: /unit/p/requests.json")
  end)

  -- @scenario specs/behaviours/cli-export.feature: Each request becomes a Postman item with its name, method, URL and headers
  it("exports each request as an item with its name, method, URL and headers", function()
    D.files["/unit/p/requests.http"] =
      http("### Create user", "POST https://api.example.com/users", "Accept: application/json", "")

    X.run { "export", "/unit/p/requests.http" }
    local item = written("/unit/p/requests.json").item[1].item[1]

    assert.is_same("Create user", item.name)
    assert.is_same("POST", item.request.method)
    assert.is_same("https://api.example.com/users", item.request.url.raw)
    assert.is_same({ key = "Accept", value = "application/json", disabled = false }, item.request.header[1])
  end)

  -- @scenario specs/behaviours/cli-export.feature: Query string pairs become parameters and a repeated key joins its values with commas
  it("turns query string pairs into parameters and joins a repeated key with commas", function()
    D.files["/unit/p/requests.http"] = http("### Search", "GET https://api.example.com/search?tag=a&tag=b&size=10")

    X.run { "export", "/unit/p/requests.http" }
    local query = written("/unit/p/requests.json").item[1].item[1].request.url.query
    local values = {}
    for _, param in ipairs(query) do
      values[param.key] = param.value
    end

    assert.is_same("a,b", values.tag)
    assert.is_same("10", values.size)
  end)

  -- @scenario specs/behaviours/cli-export.feature: A form-encoded body becomes a list of urlencoded fields
  it("exports a form-encoded body as a list of urlencoded fields", function()
    D.files["/unit/p/requests.http"] = http(
      "### Form",
      "POST https://api.example.com/form",
      "Content-Type: application/x-www-form-urlencoded",
      "",
      "name=ann&role=admin"
    )

    X.run { "export", "/unit/p/requests.http" }
    local body = written("/unit/p/requests.json").item[1].item[1].request.body
    local fields = {}
    for _, field in ipairs(body.urlencoded) do
      fields[field.key] = field.value
    end

    assert.is_same("urlencoded", body.mode)
    assert.is_same({ name = "ann", role = "admin" }, fields)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Multipart text parts are exported and a file part keeps only its file name
  it("exports the text parts and keeps only the file name of a file part", function()
    D.files["/unit/p/requests.http"] = http(
      "### Upload",
      "POST https://api.example.com/upload",
      "Content-Type: multipart/form-data; boundary=XB",
      "",
      "--XB",
      'Content-Disposition: form-data; name="title"',
      "",
      "hello",
      "--XB",
      'Content-Disposition: form-data; name="avatar"; filename="./img/photo.png"',
      "Content-Type: image/png",
      "",
      "x",
      "--XB--"
    )

    X.run { "export", "/unit/p/requests.http" }
    local body = written("/unit/p/requests.json").item[1].item[1].request.body
    local parts = {}
    for _, part in ipairs(body.formdata) do
      parts[part.key] = part
    end

    assert.is_same("formdata", body.mode)
    assert.is_same("hello", parts.title.value)
    assert.is_same("file", parts.avatar.type)
    assert.is_same("photo.png", parts.avatar.src)
  end)

  -- @scenario specs/behaviours/cli-export.feature: A GraphQL request is exported in graphql mode with the method POST
  it("exports a GraphQL request in graphql mode with the method POST", function()
    D.files["/unit/p/requests.http"] =
      http("### Users", "GRAPHQL https://api.example.com/graphql", "", "{ users { id } }")

    X.run { "export", "/unit/p/requests.http" }
    local request = written("/unit/p/requests.json").item[1].item[1].request

    assert.is_same("graphql", request.body.mode)
    assert.is_same("POST", request.method)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Only Basic and Bearer authorization is exported and other authorization headers are lost
  it("exports Bearer authorization and drops a Digest header together with its authorization", function()
    D.files["/unit/p/requests.http"] = http(
      "### Bearer",
      "GET https://api.example.com/bearer",
      "Authorization: Bearer abc123",
      "",
      "### Digest",
      "GET https://api.example.com/digest",
      "Authorization: Digest user=ann"
    )

    X.run { "export", "/unit/p/requests.http" }
    local items = written("/unit/p/requests.json").item[1].item
    local bearer, digest = items[1].request, items[2].request
    local digest_headers = vim.tbl_filter(function(header)
      return header.key:lower() == "authorization"
    end, digest.header)

    assert.is_same("bearer", bearer.auth.type)
    assert.is_same({ { key = "token", value = "abc123" } }, bearer.auth.bearer)
    assert.is_nil(digest.auth.basic)
    assert.is_nil(digest.auth.bearer)
    assert.is_same({}, digest_headers)
  end)

  -- @scenario specs/behaviours/cli-export.feature: An OAuth2 or Digest authorization header is exported as No Auth and its header is dropped
  it("exports an OAuth2 or Digest authorization as noauth and drops the header", function()
    D.files["/unit/p/requests.http"] = http(
      "### OAuth2",
      "GET https://api.example.com/oauth2",
      "Authorization: OAuth2 token=abc123",
      "",
      "### Digest",
      "GET https://api.example.com/digest",
      "Authorization: Digest user=ann"
    )

    X.run { "export", "/unit/p/requests.http" }
    local items = written("/unit/p/requests.json").item[1].item
    local oauth, digest = items[1].request, items[2].request
    local oauth_headers = vim.tbl_filter(function(header)
      return header.key:lower() == "authorization"
    end, oauth.header)
    local digest_headers = vim.tbl_filter(function(header)
      return header.key:lower() == "authorization"
    end, digest.header)

    assert.is_same("noauth", oauth.auth.type)
    assert.is_same("noauth", digest.auth.type)
    assert.is_same({}, oauth_headers)
    assert.is_same({}, digest_headers)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Variables used by the requests of a file are exported with their environment values
  it("exports the variables of every request in a file with their environment values", function()
    D.files["/unit/p/http-client.env.json"] = '{ "dev": { "base_url": "https://dev.example.com", "token": "abc" } }'
    D.files["/unit/p/requests.http"] =
      http("### Users", "GET {{base_url}}/users", "", "### Post", "POST https://api.example.com/post", "", "{{token}}")
    vim.g.kulala_selected_env = "dev"

    X.run { "export", "/unit/p/requests.http" }
    local values = {}
    for _, variable in ipairs(written("/unit/p/requests.json").variable) do
      values[variable.key] = variable.value
    end

    assert.is_same("https://dev.example.com", values.base_url)
    assert.is_same("abc", values.token)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Comment lines above a request become the description of the exported request
  it("makes the comment lines above a request the description of the exported request", function()
    D.files["/unit/p/requests.http"] = http("### Get users", "# Lists all users", "GET https://api.example.com/users")

    X.run { "export", "/unit/p/requests.http" }
    local description = written("/unit/p/requests.json").item[1].item[1].request.description

    assert.has_string(description, "Lists all users")
  end)

  -- @scenario specs/behaviours/cli-export.feature: Pre-request and post-request scripts are exported as prerequest and test events
  it("exports a pre-request script as a prerequest event and a post-request script as a test event", function()
    D.files["/unit/p/requests.http"] = http(
      "### Scripted",
      "< {%",
      '  console.log("before")',
      "%}",
      "",
      "GET https://api.example.com/scripted",
      "",
      "> {%",
      '  console.log("after")',
      "%}"
    )

    X.run { "export", "/unit/p/requests.http" }
    local events = written("/unit/p/requests.json").item[1].item[1].event
    local by_listen = {}
    for _, event in ipairs(events) do
      by_listen[event.listen] = script_text(event)
    end

    assert.has_string(by_listen.prerequest, 'console.log("before")')
    assert.has_string(by_listen.test, 'console.log("after")')
  end)

  -- @scenario specs/behaviours/cli-export.feature: A file with no requests is left out of the exported collection
  it("leaves a file with no requests out of the exported collection", function()
    D.files["/unit/api/notes.http"] = http("# Only comments here", "# And here")
    D.files["/unit/api/requests.http"] = http("### One", "GET https://api.test/one")

    X.run { "export", "/unit/api" }
    local names = vim.tbl_map(
      ---@param group kulala.test.PostmanGroup
      function(group)
        return group.name
      end,
      written("/unit/api/api.json").item
    )

    assert.is_same({ "requests" }, names)
  end)

  -- @scenario specs/behaviours/cli-export.feature: The Lua import and export functions give the same results as the commands
  it("gives the same export and import results from the Lua functions as from the commands", function()
    D.files["/unit/p/requests.http"] = http("### One", "GET https://api.test/one")
    D.files["/unit/p/collection.json"] = '{ "info": {}, "item": [] }'
    fmt_process {
      stdout = "Converted PostMan Collection: /unit/p/collection.http\n",
      write = function()
        D.files["/unit/p/collection.http"] = http("### One", "GET https://api.test/one")
      end,
    }

    local export = require("kulala.cmd.export")
    local fmt = require("kulala.formatter.fmt")

    export.export_requests("/unit/p/requests.http")
    local from_lua = written("/unit/p/requests.json")
    D.files["/unit/p/requests.json"] = nil

    X.run { "export", "/unit/p/requests.http" }
    assert.is_same(from_lua, written("/unit/p/requests.json"))

    -- Opening the converted file runs filetype detection, which reads the environment: this test needs the buffer only.
    vim.o.eventignore = "BufNewFile,BufRead"
    fmt.convert("postman", "/unit/p/collection.json")
    local lua_call = vim.deepcopy(fmt_calls[#fmt_calls])
    X.run { "import", "--from", "postman", "/unit/p/collection.json" }

    assert.is_same(lua_call, fmt_calls[#fmt_calls])
    assert.has_string(shown(), "Converted PostMan Collection")
    assert.is_truthy(D.files["/unit/p/collection.http"])
  end)
end)
