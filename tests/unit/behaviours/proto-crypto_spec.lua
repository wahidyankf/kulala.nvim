-- Unit binding for proto-crypto.feature (contract C13). Hermetic: the openssl process is a double that answers from
-- recorded digests, the temp files live in a table, and the log is captured. The production code runs unchanged.
local CRYPTO = require("kulala.cmd.crypto")
local FS = require("kulala.utils.fs")
local LOGGER = require("kulala.logger")

-- Answers computed outside this plugin with Node's crypto module: HMAC-SHA256 keyed by "key|signing input", and the
-- SHA-256 of an input. The signing input is the JWT header and payload, joined by a dot.
local SIGNING_INPUT = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJhbGljZSJ9"
local SIG_S3CRET = "iG4X-JVfvYJy3rzsCErGO9LGFikv8Egjz-G6NhqV50k"
local SIG_QUOTE = "a7PfLkriXLi6aP2DIDVjCSRx3NpWUU9n0IKqM4qz6Zc"
local HMAC_HEX = {
  ["s3cret|" .. SIGNING_INPUT] = "886e17f8955fbd8272debcec084ac63bd2c616292ff04823cfe1ba361a95e749",
  ['a"b$c|' .. SIGNING_INPUT] = "6bb3df2e4ae25cb8ba68fd83203563092471dcda56514f67d082aa338ab3e997",
}
local SHA256_HEX = {
  abc123 = "6ca13d52ca70c883e0f0bb101e425a89e8624de51db2d2392593af6a84118090",
}
local CHALLENGE_ABC123 = "bKE9UspwyIPg8LsQHkJaiehiTeUdstI5JZOvaoQRgJA"

-- State of the doubles for one test.
local files, logged, counter, rand_calls, calls, missing

-- Splits a command line into words the way sh reads the forms this plugin writes: plain words, 'single' and "double"
-- quotes, backslash escapes, and $name (expanded to nothing, since no variable is set). Returns nil for a quote that
-- is never closed, which sh reports as a syntax error.
local function shell_words(line)
  local words, word, i = {}, nil, 1
  local function take(text)
    word = (word or "") .. text
  end
  while i <= #line do
    local c = line:sub(i, i)
    if c == " " then
      if word then table.insert(words, word) end
      word, i = nil, i + 1
    elseif c == "'" then
      local close = line:find("'", i + 1, true)
      if not close then return nil end
      take(line:sub(i + 1, close - 1))
      i = close + 1
    elseif c == '"' then
      local buf, j = {}, i + 1
      while true do
        local d = line:sub(j, j)
        if d == "" then return nil end
        if d == '"' then break end
        local name = line:match("^[%a_][%w_]*", j + 1)
        if d == "\\" and line:sub(j + 1, j + 1):match('[$"\\`]') then
          buf[#buf + 1] = line:sub(j + 1, j + 1)
          j = j + 2
        elseif d == "$" and name then
          j = j + 1 + #name
        else
          buf[#buf + 1] = d
          j = j + 1
        end
      end
      take(table.concat(buf))
      i = j + 1
    elseif c == "$" and line:match("^[%a_][%w_]*", i + 1) then
      i = i + 1 + #line:match("^[%a_][%w_]*", i + 1)
    else
      take(c)
      i = i + 1
    end
  end
  if word then table.insert(words, word) end
  return words
end

local function flag_value(argv, name)
  for i, arg in ipairs(argv) do
    if arg == name then return argv[i + 1] end
  end
end

local function unhex(hex)
  return (hex:gsub("%x%x", function(pair)
    return string.char(tonumber(pair, 16))
  end))
end

-- The random bytes of one call: the first call gives bytes that Base64 writes as plus and slash, later calls differ.
local function random_bytes()
  rand_calls = rand_calls + 1
  if rand_calls == 1 then return string.rep(string.char(251, 255), 16) end
  local bytes = {}
  for i = 1, 32 do
    bytes[i] = string.char((rand_calls * 53 + i * 17) % 256)
  end
  return table.concat(bytes)
end

-- The openssl double. os.execute reports Lua 5.1 (LuaJIT) statuses: 0 for success, the raw wait status otherwise.
local function openssl(cmd)
  calls = calls + 1
  if missing then return 127 * 256 end -- command not found

  local argv = shell_words(cmd)
  if not argv then return 2 * 256 end -- the shell rejects the line as a syntax error
  if argv[1] ~= "openssl" then return 127 * 256 end

  if argv[2] == "rand" then
    files[flag_value(argv, "-out")] = random_bytes()
    return 0
  end

  if argv[2] == "dgst" then
    local input, output = argv[#argv], flag_value(argv, "-out")
    local content = files[input] or ""
    local key = flag_value(argv, "-hmac")
    local macopt = flag_value(argv, "-macopt")
    if macopt and macopt:find("^hexkey:") then key = unhex(macopt:sub(#"hexkey:" + 1)) end

    local hex = key and HMAC_HEX[key .. "|" .. content] or (not key and SHA256_HEX[content])
    if not hex then return 256 end -- openssl exits with 1 when it cannot digest the input
    files[output] = unhex(hex)
    return 0
  end

  return 256
end

local function has_error(fragment)
  ---@param entry kulala.test.Notice
  return vim.iter(logged):any(function(entry)
    return entry.level == vim.log.levels.ERROR and entry.message:find(fragment, 1, true) ~= nil
  end)
end

describe("Crypto helpers for Lua request scripts", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
    files, logged, counter, rand_calls, calls, missing = {}, {}, 0, 0, 0, false

    stub(CRYPTO.boundary, "tmpname", function()
      counter = counter + 1
      return "/unit/tmp/proto-crypto-" .. counter
    end)
    stub(CRYPTO.boundary, "execute", openssl)
    stub(CRYPTO.boundary, "remove", function(path)
      files[path] = nil
    end)
    stub(FS, "read_file", function(path)
      return files[path]
    end)
    stub(FS, "write_file", function(path, content, append)
      files[path] = append and ((files[path] or "") .. content) or content
      return true
    end)
    stub(LOGGER, "log", function(message, level)
      table.insert(logged, { message = message, level = level })
    end)
  end)

  after_each(function()
    snapshot:revert()
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets a signed JWT with three parts separated by dots
  it("returns the header, the payload and the signature joined by dots", function()
    local token = assert(CRYPTO.jwt_encode({ alg = "HS256", typ = "JWT" }, { sub = "alice" }, "s3cret"))

    local parts = vim.split(token, ".", { plain = true })
    assert.are.equal(3, #parts)
    assert.are.equal(SIGNING_INPUT, parts[1] .. "." .. parts[2])
    assert.are.equal(SIG_S3CRET, parts[3])
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets a random URL-safe PKCE verifier each time
  it("returns a 43-character URL-safe verifier, and a different one on the next call", function()
    local first = assert(CRYPTO.pkce_verifier())
    local second = assert(CRYPTO.pkce_verifier())

    assert.are.equal(43, #first)
    assert.are.equal(43, #second)
    assert.is_truthy(first:match("^[%w_%-]+$"))
    assert.is_truthy(second:match("^[%w_%-]+$"))
    assert.are_not.equal(first, second)
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets the PKCE challenge for the chosen method
  it("returns the URL-safe Base64 of the SHA-256 hash of the verifier for S256", function()
    assert.are.equal(CHALLENGE_ABC123, CRYPTO.pkce_challenge("abc123", "S256"))
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller gets the PKCE challenge for the chosen method
  it("returns the verifier itself for Plain, without running openssl", function()
    assert.are.equal("abc123", CRYPTO.pkce_challenge("abc123", "Plain"))
    assert.are.equal(0, calls)
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: An unsupported PKCE method logs an error that names the method
  it("logs an error that names the unsupported method and returns nothing", function()
    assert.is_nil(CRYPTO.pkce_challenge("abc123", "SHA-512"))
    assert.is_true(has_error("Unsupported PKCE method: SHA-512"))
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A missing openssl is reported as an openssl failure, not a read error
  it("names openssl as the failed command, not a read of the random bytes", function()
    missing = true

    assert.is_nil(CRYPTO.pkce_verifier())
    assert.is_true(has_error("openssl"))
    assert.is_false(has_error("read random bytes"))
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: An HS256 key with quotes and dollar signs still gives the correct signature
  it("signs with the key exactly as given, quotes and dollar signs included", function()
    local token = assert(CRYPTO.jwt_encode({ alg = "HS256", typ = "JWT" }, { sub = "alice" }, 'a"b$c'))

    assert.is_string(token)
    assert.are.equal(SIG_QUOTE, token:match("%.([^.]+)$"))
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller can Base64 encode text in standard or URL-safe form
  it("encodes the input in standard Base64, with plus and slash", function()
    assert.are.equal("Pz8+", CRYPTO.base64_encode_standard("??>"))
  end)

  -- @scenario specs/behaviours/proto-crypto.feature: A library caller can Base64 encode text in standard or URL-safe form
  it("encodes the input in URL-safe Base64, with hyphen and underscore", function()
    assert.are.equal("Pz8-", CRYPTO.base64_encode("??>"))
  end)
end)
