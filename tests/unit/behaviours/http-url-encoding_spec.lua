-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local DOCUMENT = require("kulala.parser.document")
local ENV = require("kulala.parser.env")
local FS = require("kulala.utils.fs")
local PARSER = require("kulala.parser.request")

-- Lines are parsed as the plugin parses a buffer. The curl command list is the process boundary: the last entry is the
-- URL curl would receive. The request and environment files are doubles.
local function parse_lines(lines)
  local requests = DOCUMENT.get_document(lines, "api.http")
  return (assert(PARSER.parse(requests, requests and requests[1])))
end

describe("HTTP URL encoding", function()
  local urlencode, urlencode_skip, urlencode_force
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    stub(ENV, "get_env", {})
    stub(FS, "write_file", true)
    urlencode = CONFIG.options.urlencode
    urlencode_skip = CONFIG.options.urlencode_skip
    urlencode_force = CONFIG.options.urlencode_force
  end)

  after_each(function()
    snapshot:revert()
    CONFIG.options.urlencode = urlencode
    CONFIG.options.urlencode_skip = urlencode_skip
    CONFIG.options.urlencode_force = urlencode_force
  end)

  -- @scenario specs/behaviours/http-url-encoding.feature: urlencode_skip and urlencode_force change which characters are encoded
  it("keeps the skipped characters and encodes the forced ones", function()
    local rows = {
      { "urlencode_skip", "%+", "GET https://api.example.com/search?q=a+b", "https://api.example.com/search?q=a+b" },
      {
        "urlencode_force",
        "%(%)",
        "GET https://api.example.com/search?q=(b)",
        "https://api.example.com/search?q=%28b%29",
      },
    }

    for _, row in ipairs(rows) do
      CONFIG.options.urlencode_skip = urlencode_skip
      CONFIG.options.urlencode_force = urlencode_force
      CONFIG.options[row[1]] = row[2]

      local request = parse_lines { row[3] }

      assert.is_table(request, row[1])
      assert.equal(row[4], request.cmd[#request.cmd], row[1])
    end
  end)

  -- @scenario specs/behaviours/http-url-encoding.feature: Query values are URL encoded unless skipencoded keeps existing escapes
  it("encodes a raw space under both options and keeps an already encoded value as it is", function()
    local rows = {
      { "always", "q=a b", "q=a%20b" },
      { "skipencoded", "q=a b", "q=a%20b" },
      { "always", "q=a%20b", "q=a%20b" },
      { "skipencoded", "q=a%20b", "q=a%20b" },
    }

    for _, row in ipairs(rows) do
      CONFIG.options.urlencode = row[1]

      local request = parse_lines { "GET https://api.example.com/search?" .. row[2] }

      assert.is_table(request, row[1] .. " " .. row[2])
      assert.equal("https://api.example.com/search?" .. row[3], request.cmd[#request.cmd], row[1] .. " " .. row[2])
    end
  end)
end)
