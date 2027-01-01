-- Unit coverage of kulala.utils.uri: percent decoding, and the buffer of a URI on a Neovim that has vim.uri.to_buf and
-- on one that does not (0.11 and 0.12). The expected names are what vim.uri_to_fname of Neovim 0.12 returns. The
-- editor's buffer function is a double, so no buffer is made.
local Uri = require("kulala.utils.uri")
local stub = require("luassert.stub")

describe("kulala.utils.uri", function()
  local snapshot, uri_api, names

  before_each(function()
    snapshot = assert:snapshot()
    uri_api = rawget(vim, "uri")
    names = {}
    stub(vim.fn, "bufadd", function(name)
      names[#names + 1] = name
      return 7
    end)
  end)

  after_each(function()
    rawset(vim, "uri", uri_api)
    snapshot:revert()
  end)

  describe("decode", function()
    it("decodes each percent escape, in either case, byte by byte", function()
      assert.equal("a b~//\195\169", Uri.decode("a%20b%7e%2F%2f%C3%A9"))
    end)

    it("leaves a plus sign and an incomplete escape as they are", function()
      assert.equal("a+b 100%zz %2 %", Uri.decode("a+b%20100%zz %2 %"))
    end)

    it("returns the string alone", function()
      assert.equal(1, select("#", Uri.decode("a%20b")))
    end)
  end)

  describe("to_bufnr without vim.uri.to_buf", function()
    before_each(function()
      rawset(vim, "uri", {})
    end)

    local cases = {
      { "a file, decoded", "file:///tmp/a%20b.http", "/tmp/a b.http" },
      { "a file with a fragment, which is dropped", "file:///tmp/a.http#top", "/tmp/a.http" },
      { "a file whose name holds an encoded #", "file:///tmp/a%23b.http", "/tmp/a#b.http" },
      { "a file with a query, which is part of the name", "file:///tmp/a.http?x=1", "/tmp/a.http?x=1" },
      { "a file with one slash", "file:/tmp/a.http", "/tmp/a.http" },
      { "a file with more than three slashes", "file:////server/a.http", "/server/a.http" },
      { "a file with no slash", "file:a.http", "file:a.http" },
      { "a Windows drive", "file:///C:/dir/a%20b.http", "C:\\dir\\a b.http" },
      { "another scheme", "kulala://scratchpad", "kulala://scratchpad" },
      { "another scheme, neither decoded nor cut", "jdt://a/b%20c#d", "jdt://a/b%20c#d" },
      { "a scheme with no slashes", "untitled:Untitled-1", "untitled:Untitled-1" },
      { "an upper case file scheme, which is not the file scheme", "FILE:///tmp/a", "FILE:///tmp/a" },
    }

    for _, case in ipairs(cases) do
      local what, uri, name = case[1], case[2], case[3]

      it("adds the buffer of " .. what, function()
        assert.equal(7, Uri.to_bufnr(uri))
        assert.are.same({ name }, names)
      end)
    end

    it("refuses a string with no scheme", function()
      assert.has_error(function()
        Uri.to_bufnr("/tmp/a.http")
      end)
      assert.are.same({}, names)
    end)
  end)

  describe("to_bufnr with vim.uri.to_buf", function()
    it("gives the URI to Neovim and returns its buffer", function()
      local asked = {}
      rawset(vim, "uri", {
        to_buf = function(uri)
          asked[#asked + 1] = uri
          return 11
        end,
      })

      assert.equal(11, Uri.to_bufnr("file:///tmp/a%20b.http"))
      assert.are.same({ "file:///tmp/a%20b.http" }, asked)
      assert.are.same({}, names)
    end)
  end)
end)
