local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Kulala = require("kulala")

local h = require("test_helper")

-- Real files and real buffers: each .http file is written to a temp folder and opened, so the headers, the variables and
-- the environment file are read from disk as a user's files are. The curl command is the stubbed one: curl never starts,
-- and the command it would run is recorded. No network is used.

local function arg_after(cmd, flag)
  for i, arg in ipairs(cmd) do
    if arg == flag then return cmd[i + 1] end
  end
end

local function header_args(cmd)
  local headers = {}
  for i, arg in ipairs(cmd) do
    if arg == "-H" then table.insert(headers, cmd[i + 1]) end
  end
  return headers
end

local function text_of(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

-- The text of the result window, or "" when it is not open.
local function result_text()
  local buf = h.get_kulala_buf()
  return buf > 0 and text_of(buf) or ""
end

describe("Authorization header forms (integration)", function()
  local dir, curl, system, output, sent, saved_options

  local function open_http(name, lines)
    local path = dir .. "/" .. name
    vim.fn.writefile(lines, path)
    vim.cmd.edit(path)
    return path
  end

  -- Sends the request in the current buffer and returns the curl command that the run started.
  local function run_current()
    local before = #sent
    Kulala.run()
    vim.wait(3000, function()
      return #sent > before
    end, 5)
    return sent[before + 1]
  end

  local function shows(text)
    return vim.wait(3000, function()
      return result_text():find(text, 1, true) ~= nil
    end, 5)
  end

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    sent = {}
    curl = h.Curl.stub { ["*"] = { stats = '{"response_code": 200}' } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        table.insert(sent, sys.args.cmd)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    CONFIG.setup {
      default_view = "body",
      display_mode = "split",
      debug = true,
      global_keymaps = true,
      global_keymaps_prefix = "",
    }
    DB.global_data.responses = {}
    DB.global_data.replay = nil
    dir = vim.fn.tempname() .. "-proto-authorization"
    vim.fn.mkdir(dir, "p")
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.g.kulala_selected_env = nil
    DB.data = nil
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: Basic user and password are sent Base64 encoded
  it("sends Basic user and password as curl basic credentials from a real file", function()
    open_http("basic.http", { "GET https://api.example.com/private", "Authorization: Basic alice:s3cret" })

    local cmd = run_current()

    assert.is_true(vim.tbl_contains(cmd, "--basic"))
    assert.is_same("alice:s3cret", arg_after(cmd, "-u"))
    for _, header in ipairs(header_args(cmd)) do
      assert.is_nil(header:find("alice:s3cret", 1, true))
    end
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: A Base64 Basic value is sent unchanged
  it("keeps a Base64 Basic header exactly as written in a real file", function()
    open_http("encoded.http", { "GET https://api.example.com/private", "Authorization: Basic YWxpY2U6czNjcmV0" })

    local cmd = run_current()

    assert.is_false(vim.tbl_contains(cmd, "--basic"))
    ---@param header string
    assert.is_true(vim.iter(header_args(cmd)):any(function(header)
      return header:match("^Authorization:%s*Basic YWxpY2U6czNjcmV0$") ~= nil
    end))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: Digest user and password answer the digest challenge of the server
  it("answers a digest challenge with the user and password and shows the response", function()
    curl.stub { ["https://api.example.com/private"] = { headers = "HTTP/1.1 200 OK\n", body = "digest-answer-ok" } }
    open_http("digest.http", { "GET https://api.example.com/private", "Authorization: Digest alice:s3cret" })

    local cmd = run_current()

    assert.is_true(vim.tbl_contains(cmd, "--digest"))
    assert.is_same("alice:s3cret", arg_after(cmd, "-u"))
    assert.is_true(shows("digest-answer-ok"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: NTLM user and password answer the NTLM challenge of the server
  it("answers an NTLM challenge with the user and password and shows the response", function()
    curl.stub { ["https://api.example.com/private"] = { headers = "HTTP/1.1 200 OK\n", body = "ntlm-answer-ok" } }
    open_http("ntlm.http", { "GET https://api.example.com/private", "Authorization: NTLM alice:s3cret" })

    local cmd = run_current()

    assert.is_true(vim.tbl_contains(cmd, "--ntlm"))
    assert.is_same("alice:s3cret", arg_after(cmd, "-u"))
    assert.is_true(shows("ntlm-answer-ok"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: A bare Negotiate header uses the default credentials of the session
  it("sends a bare Negotiate header with empty credentials and shows the response", function()
    curl.stub { ["https://api.example.com/private"] = { headers = "HTTP/1.1 200 OK\n", body = "negotiate-answer-ok" } }
    open_http("negotiate.http", { "GET https://api.example.com/private", "Authorization: Negotiate" })

    local cmd = run_current()

    assert.is_true(vim.tbl_contains(cmd, "--negotiate"))
    assert.is_same(":", arg_after(cmd, "-u"))
    assert.is_true(shows("negotiate-answer-ok"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: AWS credentials with a session token sign the request
  it("signs an AWS request with the session token, region and service from a real file", function()
    open_http("aws.http", {
      "GET https://api.example.com/private",
      "Authorization: AWS exampleKeyId exampleSecret token:exampleToken region:us-east-1 service:s3",
    })

    local cmd = run_current()

    assert.is_same("aws:amz:us-east-1:s3", arg_after(cmd, "--aws-sigv4"))
    assert.is_same("exampleKeyId:exampleSecret", arg_after(cmd, "-u"))
    assert.is_true(vim.tbl_contains(header_args(cmd), "x-amz-security-token:exampleToken"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: Variables in the Authorization header are replaced before sending
  it("replaces the file variables in a Basic header before curl runs", function()
    open_http("vars.http", {
      "@Username = alice",
      "@Password = s3cret",
      "",
      "GET https://api.example.com/private",
      "Authorization: Basic {{Username}}:{{Password}}",
    })

    local cmd = run_current()

    assert.is_true(vim.tbl_contains(cmd, "--basic"))
    assert.is_same("alice:s3cret", arg_after(cmd, "-u"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: An AWS header with only a key and secret signs the request without an error
  it("signs an AWS header with only a key and secret from a real file, with no error shown", function()
    open_http(
      "aws-keys.http",
      { "GET https://api.example.com/private", "Authorization: AWS exampleKeyId exampleSecret" }
    )

    local cmd = run_current()

    assert.is_same("aws:amz", arg_after(cmd, "--aws-sigv4"))
    assert.is_same("exampleKeyId:exampleSecret", arg_after(cmd, "-u"))
    ---@param line string
    assert.is_false(vim.iter(output.log):any(function(line)
      return line:find("error", 1, true) ~= nil
    end))
  end)
end)
