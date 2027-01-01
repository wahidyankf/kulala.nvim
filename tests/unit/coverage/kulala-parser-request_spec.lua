-- Unit coverage for lua/kulala/parser/request.lua: the request that the parser builds from a document. The document is
-- parsed from lines; the file system and the curl process are the doubles of tests/unit/behaviours/doubles.lua.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Doc = require("kulala.parser.document")
local Fs = require("kulala.utils.fs")
local Logger = require("kulala.logger")
local Request = require("kulala.parser.request")
local Std = require("unit.coverage.stdlib_doubles")

-- The text with every run of white space made one space, and the ends trimmed.
local function squash(text)
  local one_line = text:gsub("%s+", " ")
  return vim.trim(one_line)
end

-- Parses the first request of a document given as lines, and returns the request the parser builds from it.
local function parse(lines)
  local requests = assert(Doc.get_document(lines))
  return (assert(Request.parse(requests, requests[1])))
end

describe("request parser", function()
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

  it("keeps a gRPC flag value that is written before the address", function()
    local request = parse { "### Grpc", "GRPC -H x-token localhost:50051/Greeter/SayHello" }

    assert.is_same({ { "H", "x-token" } }, request.grpc.flags)
    assert.is_true(vim.tbl_contains(request.cmd, "x-token"))
  end)

  it("encodes the characters of a URL fragment and keeps its hash", function()
    local request = parse { "### Fragment", "GET https://api.test/a#frag ment" }

    assert.is_same("https://api.test/a#frag%20ment", request.url)
  end)

  it("includes a GraphQL file as one query, with its comments removed and the result written as JSON", function()
    D.files["/unit/p/query.graphql"] = "# leading comment\nquery Users {\n  users { id } # trailing\n}\n"
    Std.replace(
      Fs,
      "include_file",
      spy.new(function(handle, path)
        handle:write(D.files[path])
        return true
      end)
    )
    local request = parse {
      "### Include",
      "POST https://api.test/graphql",
      "Content-Type: application/json",
      "",
      "< /unit/p/query.graphql",
    }

    local query = vim.json.decode(D.files[request.body_temp_file]).query

    assert.is_nil(query:find("#", 1, true))
    assert.is_same("query Users { users { id } }", squash(query))
  end)

  it("reads the query of a GraphQL request body, with a file included inside the query", function()
    D.files["/unit/p/fields.graphql"] = "users { id }\n"
    local request = parse {
      "### Graphql",
      "GRAPHQL https://api.test/graphql",
      "",
      "mutation Create {",
      "< /unit/p/fields.graphql",
      "}",
    }

    assert.is_same("mutation Create { users { id } }", squash(vim.json.decode(request.body_computed).query))
  end)

  it("warns that a file could not be included and sends the rest of the body", function()
    local warn = stub(Logger, "warn")
    D.files["/unit/p/upload.txt"] = "payload"
    stub(Fs, "include_file", false)
    local request = parse {
      "### Upload",
      "POST https://api.test/upload",
      "Content-Type: text/plain",
      "",
      "< /unit/p/upload.txt",
    }

    assert.stub(warn).was_called_with("The file '/unit/p/upload.txt' could not be included. Skipping ...")
    assert.is_truthy(request.body_temp_file)
  end)

  it("logs an error and sends no body when the temporary body file cannot be written", function()
    local error_log = stub(Logger, "error")
    local failing = {
      write = function()
        return false
      end,
      close = function()
        return true
      end,
    }
    stub(Fs, "open_handle", failing)

    parse {
      "### Body",
      "POST https://api.test/body",
      "Content-Type: application/json",
      "",
      '{ "a": 1 }',
    }

    assert.stub(error_log).was_called_with("Failed to create a temporary file for the request body")
  end)

  it("adds each custom curl flag as an option, and keeps the data-urlencode marker out of the command", function()
    local request = { cmd = {}, curl = { flags = { m = "5", compressed = "", ["data-urlencode"] = "" } } }

    local flags = Request.process_custom_curl_flags(request)

    assert.is_true(vim.tbl_contains(request.cmd, "-m"))
    assert.is_true(vim.tbl_contains(request.cmd, "5"))
    assert.is_true(vim.tbl_contains(request.cmd, "--compressed"))
    assert.is_false(vim.tbl_contains(request.cmd, "--data-urlencode"))
    assert.is_same("", request.curl.flags["data-urlencode"])
    assert.is_same(flags, request.cmd)
  end)

  it("adds --insecure once for a curl tag when the config already adds --insecure", function()
    stub(DB, "find_unique", function()
      return nil
    end)
    stub(CONFIG, "get", function()
      return { additional_curl_options = { "--insecure" } }
    end)
    local request = { cmd = {}, curl = { flags = { insecure = "" } } }

    Request.process_custom_curl_flags(request)

    assert.is_same({ "--insecure" }, request.cmd)
  end)

  it("adds -k once for a curl tag when the config already adds -k", function()
    stub(DB, "find_unique", function()
      return nil
    end)
    stub(CONFIG, "get", function()
      return { additional_curl_options = { "-k" } }
    end)
    local request = { cmd = {}, curl = { flags = { k = "" } } }

    Request.process_custom_curl_flags(request)

    assert.is_same({ "-k" }, request.cmd)
  end)

  it("adds --insecure for a curl tag when nothing else adds it", function()
    stub(DB, "find_unique", function()
      return nil
    end)
    stub(CONFIG, "get", function()
      return { additional_curl_options = {} }
    end)
    local request = { cmd = {}, curl = { flags = { insecure = "" } } }

    Request.process_custom_curl_flags(request)

    assert.is_same({ "--insecure" }, request.cmd)
  end)

  it(
    "reads the key and the secret of an AWS authorization header whose words are split by more than one space",
    function()
      local request = parse { "GET https://api.test/aws", "Authorization: AWS  AKID   SECRET  region:eu-west-1" }

      assert.is_truthy(vim.tbl_contains(request.cmd, "AKID:SECRET"), vim.inspect(request.cmd))
      assert.is_truthy(vim.tbl_contains(request.cmd, "aws:amz:eu-west-1"), vim.inspect(request.cmd))
    end
  )
end)
