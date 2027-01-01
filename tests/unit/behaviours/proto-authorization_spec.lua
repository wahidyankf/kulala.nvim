-- Unit binding for proto-authorization.feature.
-- Hermetic: the document is parsed and run through the real command queue, and curl is the doubles' curl (no process,
-- no network). The argument list that reaches curl is what the caller hands over; the wire encoding (Base64, digest,
-- NTLM, SigV4) is curl's own work and is not reachable without a network.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Kulala = require("kulala")
local UI = require("kulala.ui")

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

local function result_text()
  local buf = UI.get_kulala_buffer()
  return buf and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") or ""
end

-- Puts the document in a scratch buffer, runs it and returns the curl command it sent (nil if none was sent).
local function send(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_set_name(buf, "/unit/doc-" .. buf .. ".http")
  vim.api.nvim_set_current_buf(buf)
  DB.set_current_buffer(buf)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })

  local before = #D.sent
  Kulala.run()
  vim.wait(3000, function()
    return #D.sent > before
  end, 5)
  return D.sent[before + 1]
end

-- True once the result window holds the text: the response is shown to the user.
local function shows(text)
  return vim.wait(3000, function()
    return result_text():find(text, 1, true) ~= nil
  end, 5)
end

describe("Authorization header forms (unit)", function()
  before_each(function()
    D.install()
    CONFIG.get().initialized = true
    CONFIG.get().default_view = "body"
  end)

  after_each(function()
    pcall(Kulala.close)
    D.reset()
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: Basic user and password are sent Base64 encoded
  it("hands Basic user and password to curl and keeps them out of a plain header", function()
    local cmd = send { "GET https://api.example.com/private", "Authorization: Basic alice:s3cret" }

    assert.is_true(vim.tbl_contains(cmd, "--basic"))
    assert.is_same("alice:s3cret", arg_after(cmd, "-u"))
    for _, header in ipairs(header_args(cmd)) do
      assert.is_nil(header:find("alice:s3cret", 1, true))
    end
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: A Base64 Basic value is sent unchanged
  it("keeps a Base64 Basic header exactly as written", function()
    local cmd = send { "GET https://api.example.com/private", "Authorization: Basic YWxpY2U6czNjcmV0" }

    assert.is_false(vim.tbl_contains(cmd, "--basic"))
    ---@param h string
    assert.is_true(vim.iter(header_args(cmd)):any(function(h)
      return h:match("^Authorization:%s*Basic YWxpY2U6czNjcmV0$") ~= nil
    end))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: Digest user and password answer the digest challenge of the server
  it("hands Digest user and password to curl and shows the server response", function()
    D.replies["*"] = { headers = 'HTTP/1.1 200 OK\nWWW-Authenticate: Digest realm="api"\n', body = "digest-answer-ok" }
    local cmd = send { "GET https://api.example.com/private", "Authorization: Digest alice:s3cret" }

    assert.is_true(vim.tbl_contains(cmd, "--digest"))
    assert.is_same("alice:s3cret", arg_after(cmd, "-u"))
    assert.is_true(shows("digest-answer-ok"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: NTLM user and password answer the NTLM challenge of the server
  it("hands NTLM user and password to curl and shows the server response", function()
    D.replies["*"] = { headers = "HTTP/1.1 200 OK\nWWW-Authenticate: NTLM\n", body = "ntlm-answer-ok" }
    local cmd = send { "GET https://api.example.com/private", "Authorization: NTLM alice:s3cret" }

    assert.is_true(vim.tbl_contains(cmd, "--ntlm"))
    assert.is_same("alice:s3cret", arg_after(cmd, "-u"))
    assert.is_true(shows("ntlm-answer-ok"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: A bare Negotiate header uses the default credentials of the session
  it("hands a bare Negotiate header to curl with empty credentials and shows the server response", function()
    D.replies["*"] = { headers = "HTTP/1.1 200 OK\nWWW-Authenticate: Negotiate\n", body = "negotiate-answer-ok" }
    local cmd = send { "GET https://api.example.com/private", "Authorization: Negotiate" }

    assert.is_true(vim.tbl_contains(cmd, "--negotiate"))
    assert.is_same(":", arg_after(cmd, "-u"))
    ---@param h string
    assert.is_true(vim.iter(header_args(cmd)):all(function(h)
      return not h:find("^Authorization:")
    end))
    assert.is_true(shows("negotiate-answer-ok"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: AWS credentials with a session token sign the request
  it("hands AWS key, secret, region, service and session token to curl for SigV4 signing", function()
    local cmd = send {
      "GET https://api.example.com/private",
      "Authorization: AWS exampleKeyId exampleSecret token:exampleToken region:us-east-1 service:s3",
    }

    assert.is_same("aws:amz:us-east-1:s3", arg_after(cmd, "--aws-sigv4"))
    assert.is_same("exampleKeyId:exampleSecret", arg_after(cmd, "-u"))
    assert.is_true(vim.tbl_contains(header_args(cmd), "x-amz-security-token:exampleToken"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: Variables in the Authorization header are replaced before sending
  it("replaces the variables in a Basic header before the credentials reach curl", function()
    local cmd = send {
      "@Username = alice",
      "@Password = s3cret",
      "",
      "GET https://api.example.com/private",
      "Authorization: Basic {{Username}}:{{Password}}",
    }

    assert.is_true(vim.tbl_contains(cmd, "--basic"))
    assert.is_same("alice:s3cret", arg_after(cmd, "-u"))
  end)

  -- @scenario specs/behaviours/proto-authorization.feature: An AWS header with only a key and secret signs the request without an error
  it("signs an AWS header that has only a key and secret, with no error shown", function()
    local cmd = send { "GET https://api.example.com/private", "Authorization: AWS exampleKeyId exampleSecret" }

    assert.is_same("aws:amz", arg_after(cmd, "--aws-sigv4"))
    assert.is_same("exampleKeyId:exampleSecret", arg_after(cmd, "-u"))
    ---@param m string
    assert.is_false(vim.iter(D.messages):any(function(m)
      return m:find("error", 1, true) ~= nil
    end))
  end)
end)
