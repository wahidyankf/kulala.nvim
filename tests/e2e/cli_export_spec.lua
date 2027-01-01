-- End-to-end examples for the export command. Each test runs lua/cli/kulala_cli.lua as its own Neovim process, which
-- writes a real Postman collection file beside the .http file or inside the folder. A test reads that file back and
-- checks the collection it holds. One test calls the Lua export function in this Neovim, which writes the same file.
local cli = require("e2e.cli_helper")
local helper = require("e2e.helper")

-- Reads a collection file and decodes it.
local function collection_at(path)
  return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
end

-- Returns the request item with the given name, searching every group of the collection.
local function item_named(collection, name)
  for _, group in ipairs(collection.item) do
    for _, item in ipairs(group.item or {}) do
      if item.name == name then return item end
    end
  end
end

describe("end-to-end: CLI export to a Postman collection", function()
  local scratch

  after_each(function()
    helper.finish(nil, scratch)
    scratch = nil
  end)

  -- @scenario specs/behaviours/cli-export.feature: The export command writes a JSON collection beside a file or inside a folder
  it("writes the collection beside a file", function()
    scratch = cli.scratch { ["work/requests.http"] = { "### Get", "GET https://api.example.com/get" } }

    local result = cli.run { "export", scratch .. "/work/requests.http" }

    assert.are.equal(0, result.code)
    assert.are.equal(1, vim.fn.filereadable(scratch .. "/work/requests.json"))
  end)

  -- @scenario specs/behaviours/cli-export.feature: The export command writes a JSON collection beside a file or inside a folder
  it("writes the collection inside a folder as the folder name", function()
    scratch = cli.scratch { ["work/requests.http"] = { "### Get", "GET https://api.example.com/get" } }

    cli.run { "export", scratch .. "/work" }

    assert.are.equal(1, vim.fn.filereadable(scratch .. "/work/work.json"))
  end)

  -- @scenario specs/behaviours/cli-export.feature: A folder export collects top-level .http and .rest files and reads at most 1000
  it("collects the top-level .http and .rest files of a folder and not the subfolder", function()
    scratch = cli.scratch {
      ["api/a.http"] = { "### A", "GET https://api.example.com/a" },
      ["api/b.rest"] = { "### B", "GET https://api.example.com/b" },
      ["api/nested/c.http"] = { "### C", "GET https://api.example.com/c" },
    }

    cli.run { "export", scratch .. "/api" }
    local collection = collection_at(scratch .. "/api/api.json")

    assert.is_truthy(item_named(collection, "A"))
    assert.is_truthy(item_named(collection, "B"))
    assert.is_nil(item_named(collection, "C"))
  end)

  -- @scenario specs/behaviours/cli-export.feature: A folder export collects top-level .http and .rest files and reads at most 1000
  it("reads at most 1000 files of a folder", function()
    local files = {}
    for i = 1, 1002 do
      files[("bulk/f%04d.http"):format(i)] = { "### R" .. i, "GET https://api.example.com/r" .. i }
    end
    scratch = cli.scratch(files)

    cli.run { "export", scratch .. "/bulk" }
    local collection = collection_at(scratch .. "/bulk/bulk.json")

    assert.are.equal(1000, #collection.item)
  end)

  -- @scenario specs/behaviours/cli-export.feature: The exported JSON is written as one compact line
  it("writes the exported JSON as one compact line", function()
    scratch = cli.scratch { ["requests.http"] = { "### Get", "GET https://api.example.com/get" } }

    cli.run { "export", scratch .. "/requests.http" }
    local raw = table.concat(vim.fn.readfile(scratch .. "/requests.json", "b"), "\n")

    assert.is_truthy(vim.json.decode(raw))
    assert.is_nil(raw:gsub("\n$", ""):find("\n", 1, true))
  end)

  -- @scenario specs/behaviours/cli-export.feature: A path that does not exist is named in a message
  it("names a path that does not exist in the output", function()
    scratch = cli.scratch { ["other.txt"] = { "x" } }
    local path = vim.fs.normalize(scratch .. "/missing.http")

    local result = cli.run { "export", path }

    assert.is_truthy(result.text:find("Folder/File not found: " .. path, 1, true))
  end)

  -- @scenario specs/behaviours/cli-export.feature: After a successful export the output names the written collection
  it("names the written collection after a successful export", function()
    scratch = cli.scratch { ["requests.http"] = { "### Get", "GET https://api.example.com/get" } }
    local written = vim.fs.normalize(scratch .. "/requests.json")

    local result = cli.run { "export", scratch .. "/requests.http" }

    assert.is_truthy(result.text:find("Exported collection: " .. written, 1, true))
  end)

  -- @scenario specs/behaviours/cli-export.feature: Each request becomes a Postman item with its name, method, URL and headers
  it("exports each request as an item with its name, method, URL and header", function()
    scratch = cli.scratch {
      ["requests.http"] = {
        "### Create user",
        "POST https://api.example.com/users",
        "Accept: application/json",
      },
    }

    cli.run { "export", scratch .. "/requests.http" }
    local item = item_named(collection_at(scratch .. "/requests.json"), "Create user")

    assert.are.equal("POST", item.request.method)
    assert.are.equal("https://api.example.com/users", item.request.url.raw)
    assert.are.equal("Accept", item.request.header[1].key)
    assert.are.equal("application/json", item.request.header[1].value)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Query string pairs become parameters and a repeated key joins its values with commas
  it("turns query string pairs into parameters and joins a repeated key with commas", function()
    scratch = cli.scratch {
      ["requests.http"] = { "### Search", "GET https://api.example.com/search?tag=a&tag=b&size=10" },
    }

    cli.run { "export", scratch .. "/requests.http" }
    local query = item_named(collection_at(scratch .. "/requests.json"), "Search").request.url.query
    local values = {}
    for _, param in ipairs(query) do
      values[param.key] = param.value
    end

    assert.are.equal("a,b", values.tag)
    assert.are.equal("10", values.size)
  end)

  -- @scenario specs/behaviours/cli-export.feature: A form-encoded body becomes a list of urlencoded fields
  it("exports a form-encoded body as urlencoded fields", function()
    scratch = cli.scratch {
      ["requests.http"] = {
        "### Form",
        "POST https://api.example.com/form",
        "Content-Type: application/x-www-form-urlencoded",
        "",
        "name=ann&role=admin",
      },
    }

    cli.run { "export", scratch .. "/requests.http" }
    local body = item_named(collection_at(scratch .. "/requests.json"), "Form").request.body
    local fields = {}
    for _, field in ipairs(body.urlencoded) do
      fields[field.key] = field.value
    end

    assert.are.equal("urlencoded", body.mode)
    assert.are.equal("ann", fields.name)
    assert.are.equal("admin", fields.role)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Multipart text parts are exported and a file part keeps only its file name
  it("exports multipart text parts and keeps only the file name of a file part", function()
    scratch = cli.scratch {
      ["requests.http"] = {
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
      },
    }

    cli.run { "export", scratch .. "/requests.http" }
    local body = item_named(collection_at(scratch .. "/requests.json"), "Upload").request.body
    local parts = {}
    for _, part in ipairs(body.formdata) do
      parts[part.key] = part
    end

    assert.are.equal("formdata", body.mode)
    assert.are.equal("hello", parts.title.value)
    assert.is_truthy(tostring(parts.avatar.src):find("photo.png", 1, true))
    assert.is_nil(tostring(parts.avatar.src):find("./img", 1, true))
  end)

  -- @scenario specs/behaviours/cli-export.feature: A GraphQL request is exported in graphql mode with the method POST
  it("exports a GraphQL request in graphql mode with the method POST", function()
    scratch = cli.scratch {
      ["requests.http"] = { "### Users", "GRAPHQL https://api.example.com/graphql", "", "{ users { id } }" },
    }

    cli.run { "export", scratch .. "/requests.http" }
    local request = item_named(collection_at(scratch .. "/requests.json"), "Users").request

    assert.are.equal("graphql", request.body.mode)
    assert.are.equal("POST", request.method)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Only Basic and Bearer authorization is exported and other authorization headers are lost
  it("exports Bearer authorization and drops a Digest authorization header", function()
    scratch = cli.scratch {
      ["requests.http"] = {
        "### Bearer",
        "GET https://api.example.com/bearer",
        "Authorization: Bearer abc123",
        "",
        "### Digest",
        "GET https://api.example.com/digest",
        "Authorization: Digest user=ann",
      },
    }

    cli.run { "export", scratch .. "/requests.http" }
    local collection = collection_at(scratch .. "/requests.json")
    local bearer = item_named(collection, "Bearer").request
    local digest = item_named(collection, "Digest").request

    assert.are.equal("bearer", bearer.auth.type)
    assert.are.equal("abc123", bearer.auth.bearer[1].value)
    assert.are.equal("noauth", digest.auth.type)
    assert.is_nil(digest.auth.bearer)
    assert.is_nil(digest.auth.basic)
    ---@param h kulala.test.PostmanHeader
    assert.is_nil(vim.iter(digest.header or {}):find(function(h)
      return h.key:lower() == "authorization"
    end))
  end)

  -- @scenario specs/behaviours/cli-export.feature: An OAuth2 or Digest authorization header is exported as No Auth and its header is dropped
  it("exports an OAuth2 or Digest authorization as noauth and drops the header", function()
    scratch = cli.scratch {
      ["requests.http"] = {
        "### OAuth2",
        "GET https://api.example.com/oauth2",
        "Authorization: OAuth2 token=abc123",
        "",
        "### Digest",
        "GET https://api.example.com/digest",
        "Authorization: Digest user=ann",
      },
    }

    cli.run { "export", scratch .. "/requests.http" }
    local collection = collection_at(scratch .. "/requests.json")
    local oauth = item_named(collection, "OAuth2").request
    local digest = item_named(collection, "Digest").request

    assert.are.equal("noauth", oauth.auth.type)
    assert.are.equal("noauth", digest.auth.type)
    ---@param h kulala.test.PostmanHeader
    assert.is_nil(vim.iter(oauth.header or {}):find(function(h)
      return h.key:lower() == "authorization"
    end))
    ---@param h kulala.test.PostmanHeader
    assert.is_nil(vim.iter(digest.header or {}):find(function(h)
      return h.key:lower() == "authorization"
    end))
  end)

  -- @scenario specs/behaviours/cli-export.feature: Variables used by the requests of a file are exported with their environment values
  it("exports the variables of the requests with their environment values", function()
    scratch = cli.scratch {
      ["http-client.env.json"] = { '{ "dev": { "base_url": "https://dev.example.com", "token": "abc" } }' },
      ["requests.http"] = {
        "### Users",
        "GET {{base_url}}/users",
        "",
        "### Post",
        "POST https://api.example.com/post",
        "",
        "{{token}}",
      },
    }

    cli.run { "export", scratch .. "/requests.http" }
    local variables = {}
    for _, variable in ipairs(collection_at(scratch .. "/requests.json").variable or {}) do
      variables[variable.key] = variable.value
    end

    assert.are.equal("https://dev.example.com", variables.base_url)
    assert.are.equal("abc", variables.token)
  end)

  -- @scenario specs/behaviours/cli-export.feature: Comment lines above a request become the description of the exported request
  it("makes the comment lines above a request the description of the exported request", function()
    scratch =
      cli.scratch { ["requests.http"] = { "### Get users", "# Lists all users", "GET https://api.example.com/users" } }

    cli.run { "export", scratch .. "/requests.http" }
    local item = item_named(collection_at(scratch .. "/requests.json"), "Get users")

    assert.is_truthy(tostring(item.request.description):find("Lists all users", 1, true))
  end)

  -- @scenario specs/behaviours/cli-export.feature: Pre-request and post-request scripts are exported as prerequest and test events
  it("exports the pre-request script as a prerequest event and the post-request script as a test event", function()
    scratch = cli.scratch {
      ["requests.http"] = {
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
      },
    }

    cli.run { "export", scratch .. "/requests.http" }
    local events = {}
    for _, event in ipairs(item_named(collection_at(scratch .. "/requests.json"), "Scripted").event) do
      events[event.listen] = table.concat(vim.iter(event.script.exec):totable(), "\n")
    end

    assert.is_truthy(events.prerequest:find('console.log("before")', 1, true))
    assert.is_truthy(events.test:find('console.log("after")', 1, true))
  end)

  -- @scenario specs/behaviours/cli-export.feature: A file with no requests is left out of the exported collection
  it("leaves out a file with no requests from the exported collection", function()
    scratch = cli.scratch {
      ["api/notes.http"] = { "# just a note" },
      ["api/requests.http"] = { "### Get", "GET https://api.example.com/get" },
    }

    cli.run { "export", scratch .. "/api" }
    local groups = vim.tbl_map(
      ---@param group kulala.test.PostmanGroup
      function(group)
        return group.name
      end,
      collection_at(scratch .. "/api/api.json").item
    )

    assert.is_truthy(vim.tbl_contains(groups, "requests"))
    assert.is_false(vim.tbl_contains(groups, "notes"))
  end)

  -- @scenario specs/behaviours/cli-export.feature: The Lua import and export functions give the same results as the commands
  it("writes requests.json beside the file when the Lua export function is called", function()
    scratch = cli.scratch { ["requests.http"] = { "### Get", "GET https://api.example.com/get" } }

    require("kulala.cmd.export").export_requests(scratch .. "/requests.http")

    assert.is_truthy(item_named(collection_at(scratch .. "/requests.json"), "Get"))
  end)
end)
