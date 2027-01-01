-- Each @scenario line keeps its scenario name verbatim, which can pass 120 columns: no line-length check here.
-- Integration binding of the export scenarios (specs/behaviours/cli-export.feature). The export runs on real files in a
-- scratch folder: it reads the .http files, writes the JSON collection beside them and is checked on what it wrote. The
-- collection is read back as a user reads it when importing.

local Db = require("kulala.db")
local Fs = require("kulala.utils.fs")
local export = require("kulala.cmd.export")
local fmt = require("kulala.formatter.fmt")
local h = require("test_helper")

local function run_cli(args)
  table.insert(args, "--mono")
  _G.arg = args

  local cli = assert(loadfile("lua/cli/kulala_cli.lua"))
  return cli()
end

-- A new folder under the temporary directory. The test removes it.
local function scratch_dir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

-- Writes a file, creating its folder first.
local function write(path, content)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  assert(Fs.write_file(path, content))
end

-- The collection that a run wrote to path, as decoded JSON.
local function collection_at(path)
  local text = Fs.read_file(path)
  assert.is_truthy(text, "no collection was written to " .. path)
  return vim.json.decode((assert(text)))
end

-- The text of a script event: its inline lines or its file content.
local function script_text(event)
  local exec = event.script.exec
  return type(exec) == "table" and table.concat(exec, "\n") or exec
end

-- Whether the output stub holds the text. The stub drops the line breaks, so the text is checked as it was printed.
local function printed(output, text)
  return table.concat(output.log):find(text, 1, true) ~= nil
end

describe("cli-export", function()
  local exit_stub, output, dir

  before_each(function()
    h.delete_all_bufs()
    Db.global_update().responses = {}

    exit_stub = stub(os, "exit", function() end)
    output = h.Output.stub()
    dir = scratch_dir()
  end)

  after_each(function()
    h.delete_all_bufs()
    output.reset()
    exit_stub:revert()
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/cli-export.feature: The export command writes a JSON collection beside a file or inside a folder
  it("writes the JSON collection beside a file and inside a folder", function()
    write(dir .. "/work/requests.http", "### One\nGET https://api.test/one\n")

    run_cli { "export", dir .. "/work/requests.http" }
    assert.is_truthy(Fs.file_exists(dir .. "/work/requests.json"))

    run_cli { "export", dir .. "/work" }
    assert.is_truthy(Fs.file_exists(dir .. "/work/work.json"))
  end)

  -- @scenario specs/behaviours/cli-export.feature: A folder export collects top-level .http and .rest files and reads at most 1000
  it("collects the top-level .http and .rest files of a folder and reads at most 1000 files", function()
    write(dir .. "/api/a.http", "### A\nGET https://api.test/a\n")
    write(dir .. "/api/b.rest", "### B\nGET https://api.test/b\n")
    write(dir .. "/api/nested/c.http", "### C\nGET https://api.test/c\n")

    run_cli { "export", dir .. "/api" }
    local names = vim.tbl_map(
      ---@param group kulala.test.PostmanGroup
      function(group)
        return group.name
      end,
      collection_at(dir .. "/api/api.json").item
    )
    table.sort(names)

    assert.is_same({ "a", "b" }, names)

    for i = 1, 1001 do
      write(("%s/many/request_%04d.http"):format(dir, i), "### R\nGET https://api.test/many\n")
    end

    run_cli { "export", dir .. "/many" }

    assert.is_same(1000, #collection_at(dir .. "/many/many.json").item)
  end)

  -- @scenario specs/behaviours/cli-export.feature: The exported JSON is written as one compact line
  it("writes the exported JSON as one line of valid JSON", function()
    write(dir .. "/requests.http", "### One\nGET https://api.test/one\n")

    run_cli { "export", dir .. "/requests.http" }

    local text = assert(Fs.read_file(dir .. "/requests.json"))
    assert.is_nil(text:find("\n", 1, true))
    assert.is_truthy(vim.json.decode(text).item)
  end)

  -- @scenario specs/behaviours/cli-export.feature: A path that does not exist is named in a message
  it("names a path that does not exist in a Folder/File not found message", function()
    local missing = dir .. "/missing.http"

    run_cli { "export", missing }

    assert.is_truthy(printed(output, "Folder/File not found: " .. missing))
  end)

  -- @scenario specs/behaviours/cli-export.feature: After a successful export the output names the written collection
  it("names the written collection after a successful export", function()
    write(dir .. "/requests.http", "### One\nGET https://api.test/one\n")

    run_cli { "export", dir .. "/requests.http" }

    assert.is_truthy(printed(output, "Exported collection: " .. dir .. "/requests.json"))
  end)

  -- @scenario specs/behaviours/cli-export.feature: Query string pairs become parameters and a repeated key joins its values with commas
  it("turns query string pairs into parameters and joins a repeated key with commas", function()
    write(dir .. "/requests.http", "### Search\nGET https://api.example.com/search?tag=a&tag=b&size=10\n")

    run_cli { "export", dir .. "/requests.http" }
    local values = {}
    for _, param in ipairs(collection_at(dir .. "/requests.json").item[1].item[1].request.url.query) do
      values[param.key] = param.value
    end

    assert.is_same("a,b", values.tag)
    assert.is_same("10", values.size)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Multipart text parts are exported and a file part keeps only its file name
  it("exports the text parts and keeps only the file name of a file part", function()
    write(
      dir .. "/requests.http",
      table.concat({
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
        "--XB--",
        "",
      }, "\n")
    )

    run_cli { "export", dir .. "/requests.http" }
    local body = collection_at(dir .. "/requests.json").item[1].item[1].request.body
    local parts = {}
    for _, part in ipairs(body.formdata) do
      parts[part.key] = part
    end

    assert.is_same("formdata", body.mode)
    assert.is_same("hello", parts.title.value)
    assert.is_same("photo.png", parts.avatar.src)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Only Basic and Bearer authorization is exported and other authorization headers are lost
  it("exports Bearer authorization and drops a Digest authorization header", function()
    write(
      dir .. "/requests.http",
      "### Bearer\nGET https://api.example.com/bearer\nAuthorization: Bearer abc123\n\n"
        .. "### Digest\nGET https://api.example.com/digest\nAuthorization: Digest user=ann\n"
    )

    run_cli { "export", dir .. "/requests.http" }
    local items = collection_at(dir .. "/requests.json").item[1].item

    assert.is_same("bearer", items[1].request.auth.type)
    assert.is_same({ { key = "token", value = "abc123" } }, items[1].request.auth.bearer)
    assert.is_nil(items[2].request.auth.bearer)
    assert.is_nil(items[2].request.auth.basic)
    assert.is_same({}, items[2].request.header)
  end)

  -- @scenario specs/behaviours/cli-export.feature: An OAuth2 or Digest authorization header is exported as No Auth and its header is dropped
  it("exports an OAuth2 or Digest authorization as noauth and drops the header", function()
    write(
      dir .. "/requests.http",
      "### OAuth2\nGET https://api.example.com/oauth2\nAuthorization: OAuth2 token=abc123\n\n"
        .. "### Digest\nGET https://api.example.com/digest\nAuthorization: Digest user=ann\n"
    )

    run_cli { "export", dir .. "/requests.http" }
    local items = collection_at(dir .. "/requests.json").item[1].item
    local oauth, digest = items[1].request, items[2].request

    assert.is_same("noauth", oauth.auth.type)
    assert.is_same("noauth", digest.auth.type)
    assert.is_same({}, oauth.header)
    assert.is_same({}, digest.header)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Variables used by the requests of a file are exported with their environment values
  it("exports the variables of every request in a file with their environment values", function()
    write(dir .. "/http-client.env.json", '{ "dev": { "base_url": "https://dev.example.com", "token": "abc" } }')
    write(
      dir .. "/requests.http",
      "### Users\nGET {{base_url}}/users\n\n### Post\nPOST https://api.example.com/post\n\n{{token}}\n"
    )

    run_cli { "export", dir .. "/requests.http", "-e", "dev" }
    local values = {}
    for _, variable in ipairs(collection_at(dir .. "/requests.json").variable) do
      values[variable.key] = variable.value
    end

    assert.is_same("https://dev.example.com", values.base_url)
    assert.is_same("abc", values.token)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Comment lines above a request become the description of the exported request
  it("makes the comment lines above a request the description of the exported request", function()
    write(dir .. "/requests.http", "### Get users\n# Lists all users\nGET https://api.example.com/users\n")

    run_cli { "export", dir .. "/requests.http" }

    assert.has_string(collection_at(dir .. "/requests.json").item[1].item[1].request.description, "Lists all users")
  end)

  -- @scenario specs/behaviours/cli-export.feature: Pre-request and post-request scripts are exported as prerequest and test events
  it("exports a pre-request script as a prerequest event and a post-request script as a test event", function()
    write(
      dir .. "/requests.http",
      table.concat({
        "### Scripted",
        "< {%",
        '  console.log("before")',
        "%}",
        "",
        "GET https://api.example.com/scripted",
        "",
        "> {%",
        '  console.log("after")',
        "%}",
        "",
      }, "\n")
    )

    run_cli { "export", dir .. "/requests.http" }
    local by_listen = {}
    for _, event in ipairs(collection_at(dir .. "/requests.json").item[1].item[1].event) do
      by_listen[event.listen] = script_text(event)
    end

    assert.has_string(by_listen.prerequest, 'console.log("before")')
    assert.has_string(by_listen.test, 'console.log("after")')
  end)

  -- @scenario specs/behaviours/cli-export.feature: A file with no requests is left out of the exported collection
  it("leaves a file with no requests out of the exported collection", function()
    write(dir .. "/api/notes.http", "# Only comments here\n# And here\n")
    write(dir .. "/api/requests.http", "### One\nGET https://api.test/one\n")

    run_cli { "export", dir .. "/api" }
    local names = vim.tbl_map(
      ---@param group kulala.test.PostmanGroup
      function(group)
        return group.name
      end,
      collection_at(dir .. "/api/api.json").item
    )

    assert.is_same({ "requests" }, names)
  end)

  -- @scenario specs/behaviours/cli-export.feature: The Lua import and export functions give the same results as the commands
  it("gives the same export and import results from the Lua functions as from the commands", function()
    write(dir .. "/requests.http", "### One\nGET https://api.test/one\n")
    write(
      dir .. "/collection.json",
      table.concat(vim.fn.readfile("tests/functional/fixtures/export/export.json"), "\n")
    )

    export.export_requests(dir .. "/requests.http")
    local from_lua = Fs.read_file(dir .. "/requests.json")
    assert.is_truthy(from_lua)
    vim.fn.delete(dir .. "/requests.json")

    run_cli { "export", dir .. "/requests.http" }
    assert.is_same(from_lua, Fs.read_file(dir .. "/requests.json"))

    fmt.convert("postman", dir .. "/collection.json")
    local converted_lua = Fs.read_file(dir .. "/collection.http")
    assert.has_string(assert(converted_lua), "GET")
    vim.fn.delete(dir .. "/collection.http")

    run_cli { "import", "--from", "postman", dir .. "/collection.json" }
    assert.is_same(converted_lua, Fs.read_file(dir .. "/collection.http"))
  end)

  -- @scenario specs/behaviours/cli-export.feature: Each request becomes a Postman item with its name, method, URL and headers
  it("exports each request as an item with its name, method, URL and headers", function()
    write(dir .. "/requests.http", "### Create user\nPOST https://api.example.com/users\nAccept: application/json\n")

    run_cli { "export", dir .. "/requests.http" }
    local item = collection_at(dir .. "/requests.json").item[1].item[1]

    assert.is_same("Create user", item.name)
    assert.is_same("POST", item.request.method)
    assert.is_same("https://api.example.com/users", item.request.url.raw)
    assert.is_same({ key = "Accept", value = "application/json", disabled = false }, item.request.header[1])
  end)

  -- @scenario specs/behaviours/cli-export.feature: A form-encoded body becomes a list of urlencoded fields
  it("exports a form-encoded body as a list of urlencoded fields", function()
    write(
      dir .. "/requests.http",
      "### Form\nPOST https://api.example.com/form\n"
        .. "Content-Type: application/x-www-form-urlencoded\n\nname=ann&role=admin\n"
    )

    run_cli { "export", dir .. "/requests.http" }
    local body = collection_at(dir .. "/requests.json").item[1].item[1].request.body
    local fields = {}
    for _, field in ipairs(body.urlencoded) do
      fields[field.key] = field.value
    end

    assert.is_same("urlencoded", body.mode)
    assert.is_same({ name = "ann", role = "admin" }, fields)
  end)

  -- @scenario specs/behaviours/cli-export.feature: A GraphQL request is exported in graphql mode with the method POST
  it("exports a GraphQL request in graphql mode with the method POST", function()
    write(dir .. "/requests.http", "### Users\nGRAPHQL https://api.example.com/graphql\n\n{ users { id } }\n")

    run_cli { "export", dir .. "/requests.http" }
    local request = collection_at(dir .. "/requests.json").item[1].item[1].request

    assert.is_same("graphql", request.body.mode)
    assert.is_same("POST", request.method)
  end)
end)
