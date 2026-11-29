-- Binding lines hold verbatim scenario names (contract C13), so some pass the 120-column limit.
local CONFIG = require("kulala.config")
local Cmd = require("kulala.cmd")
local h = require("test_helper")

-- Integration level: the buffer, the request file and the temp files are real; curl is the stubbed process, and the
-- last argv entry is the URL the server would receive.
describe("HTTP URL encoding (integration)", function()
  local curl, system, sent

  local function send()
    local finished = false
    Cmd.run_parser(nil, nil, function()
      finished = true
    end)
    vim.wait(3000, function()
      return finished
    end, 10)
    return sent
  end

  local function fixture(name)
    return table.concat(vim.fn.readfile(vim.fs.joinpath(vim.uv.cwd(), "tests/functional/fixtures", name)), "\n")
  end

  before_each(function()
    h.delete_all_bufs()
    curl = h.Curl.stub {
      ["*"] = {
        stats = fixture("stats.json"),
        headers = fixture("request_2_headers.txt"),
      },
    }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        sent = sys.args.cmd
        curl.request(sys)
      end,
    })
    sent = nil
    CONFIG.setup { default_view = "body", display_mode = "split", debug = true }
  end)

  after_each(function()
    h.delete_all_bufs()
    CONFIG.options.urlencode_skip = ""
    CONFIG.options.urlencode_force = ""
    CONFIG.options.urlencode = "always"
    curl.reset()
    system.reset()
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
      CONFIG.options[row[1]] = row[2]
      h.create_buf({ row[3] }, "test.http")

      local cmd = send()
      assert.is_table(cmd, row[1])
      assert.equal(row[4], cmd[#cmd], row[1])

      CONFIG.options[row[1]] = ""
      h.delete_all_bufs()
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
      h.create_buf({ "GET https://api.example.com/search?" .. row[2] }, "test.http")

      local cmd = send()
      assert.is_table(cmd, row[1] .. " " .. row[2])
      assert.equal("https://api.example.com/search?" .. row[3], cmd[#cmd], row[1] .. " " .. row[2])

      h.delete_all_bufs()
    end
  end)
end)
