-- Unit coverage for lua/kulala/cmd/export.lua: the Postman export of a file, a folder or the current buffer. The file
-- system is the in-memory double of tests/unit/behaviours/doubles.lua, and the folder listing is a stub of the
-- wrapper.
local D = require("unit.behaviours.doubles")
local Export = require("kulala.cmd.export")
local Fs = require("kulala.utils.fs")

local function http(...)
  return table.concat({ ... }, "\n")
end

local function first_request(collection)
  return collection.item[1].item[1].request
end

describe("export of a request", function()
  local snapshot

  before_each(function()
    D.install()
    D.cur_dir = "/unit/p"
    snapshot = assert:snapshot()
    stub(vim.fn, "isdirectory", 0)
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
  end)

  it("joins the repeated values of an array query parameter into one comma-separated value", function()
    D.files["/unit/p/a.http"] = http("### Colors", "GET https://api.test/get?colors[]=red&colors[]=blue")

    local query = first_request(Export.export_requests("/unit/p/a.http")).url.query

    assert.is_same(1, #query)
    assert.is_same("colors", query[1].key)
    assert.is_same("red,blue", query[1].value)
  end)

  it("exports a URL without a path as the root path", function()
    D.files["/unit/p/a.http"] = http("### Root", "GET https://api.test")

    local url = first_request(Export.export_requests("/unit/p/a.http")).url

    assert.is_same("api.test", url.host)
    assert.is_same("/", url.path)
  end)

  it("exports Basic authorization as the user name and password of the header", function()
    D.files["/unit/p/a.http"] = http("### Basic", "GET https://api.test/basic", "Authorization: Basic alice:secret")

    local auth = first_request(Export.export_requests("/unit/p/a.http")).auth

    assert.is_same("basic", auth.type)
    assert.is_same({ { key = "username", value = "alice" }, { key = "password", value = "secret" } }, auth.basic)
  end)

  it("exports an authorization that is neither Basic nor Bearer as No Auth, and drops its header", function()
    D.files["/unit/p/a.http"] = http("### OAuth", "GET https://api.test/oauth", "Authorization: OAuth2 token=abc123")

    local request = first_request(Export.export_requests("/unit/p/a.http"))

    assert.is_same("noauth", request.auth.type)
    assert.is_same({}, request.header)
  end)

  it("exports a script file as an event, and leaves out a script file that cannot be read", function()
    D.files["/unit/p/pre.js"] = "request.variables.set('a', '1')"
    D.files["/unit/p/a.http"] = http(
      "### Present",
      "< /unit/p/pre.js",
      "GET https://api.test/present",
      "",
      "### Missing",
      "< /unit/p/missing.js",
      "GET https://api.test/missing"
    )

    local collection = assert(Export.export_requests("/unit/p/a.http"))
    local present, missing = collection.item[1].item[1], collection.item[1].item[2]

    assert.is_same(1, #present.event)
    assert.is_same("/unit/p/pre.js", present.event[1].script.name)
    assert.is_same("request.variables.set('a', '1')", present.event[1].script.exec)
    assert.is_same(0, #missing.event)
  end)

  it("exports the folder of the current buffer when the action asks for a folder export", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, "/unit/p/a.http")
    vim.api.nvim_set_current_buf(buf)
    D.bufs[#D.bufs + 1] = buf
    D.files["/unit/p/a.http"] = http("### Folder", "GET https://api.test/folder")
    stub(vim.fn, "isdirectory", 1)
    local find = stub(Fs, "find_all_http_files", { "/unit/p/a.http" })

    -- the code action that the language server passes carries its command as a string
    local action = { command = "export_folder" }
    local collection = assert(Export.export_requests(action --[[@as lsp.CodeAction]]))

    assert.stub(find).was_called_with("/unit/p")
    assert.is_same("p", collection.info.name)
    assert.is_truthy(D.files["/unit/p/p.json"])
    assert.is_same("a", collection.item[1].name)
  end)
end)
