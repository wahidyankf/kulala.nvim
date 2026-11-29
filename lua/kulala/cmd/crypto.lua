---@diagnostic disable: undefined-field
local Config = require("kulala.config")
local Fs = require("kulala.utils.fs")
local Json = require("kulala.utils.json")
local Logger = require("kulala.logger")

local M = {}

-- The process and temp-file calls, behind one table so a unit test can double them (tests/unit/README.md).
M.boundary = {
  tmpname = function()
    return os.tmpname()
  end,
  execute = function(cmd)
    return os.execute(cmd)
  end,
  remove = function(path)
    return os.remove(path)
  end,
}

---Base64 encode the input string (standard encoding for OAuth2 Basic auth)
---@param input string Input string to be encoded
---@return string Standard Base64 encoded string
M.base64_encode_standard = function(input)
  return vim.base64.encode(input)
end

---Base64url encode the input string (URL-safe encoding for PKCE, JWT, etc.)
---@param input string Input string to be encoded
---@return string Base64url encoded string
M.base64_encode = function(input)
  return vim.base64.encode(input):gsub("+", "-"):gsub("/", "_"):gsub("=+$", "")
end

local function openssl_path()
  return Config.get().openssl_path or "openssl"
end

-- os.execute gives the raw wait status in Lua 5.1 (LuaJIT), where 0 is the only success. Lua 5.2 and later give true.
local function succeeded(status)
  return status == 0 or status == true
end

---Generate a random PKCE verifier
---@return string|nil PKCE verifier
M.pkce_verifier = function()
  local err_msg = "Failure to generate PKCE verifier: "

  local output_file = M.boundary.tmpname()
  local cmd = ("%s rand -out %s 32"):format(openssl_path(), output_file)

  local ret = M.boundary.execute(cmd)
  if not succeeded(ret) then return Logger.error(err_msg .. "openssl rand failed") end

  local verifier = Fs.read_file(output_file, true)
  M.boundary.remove(output_file)

  if not verifier then return Logger.error(err_msg .. "failed to read random bytes") end

  return M.base64_encode(verifier)
end

---Generate a PKCE challenge from the verifier
---@param verifier string PKCE verifier
---@param method string PKCE method "Plain"|"S256" (default: "S256")
---@return string|nil PKCE challenge
M.pkce_challenge = function(verifier, method)
  method = method or "S256"

  if method:lower() == "plain" then return verifier end
  if method:lower() ~= "s256" then return Logger.error("Unsupported PKCE method: " .. method) end

  local err_msg = "Failure to generate PKCE challenge: "

  local input_file = M.boundary.tmpname()
  if not Fs.write_file(input_file, verifier, true) then return Logger.error(err_msg .. "failed to open temp file") end

  local output_file = M.boundary.tmpname()
  local cmd = ("%s dgst -sha256 -binary -out %s %s"):format(openssl_path(), output_file, input_file)

  local ret = M.boundary.execute(cmd)
  if not succeeded(ret) then
    M.boundary.remove(input_file)
    return Logger.error(err_msg .. "failed to generate SHA256 hash")
  end

  local hash = Fs.read_file(output_file, true)
  if not hash then
    M.boundary.remove(input_file)
    return Logger.error(err_msg .. "failed to open hash output file")
  end

  M.boundary.remove(input_file)
  M.boundary.remove(output_file)

  return M.base64_encode(hash)
end

---@class JWTPayload
---@field iss? string Issuer
---@field sub? string Subject
---@field scope? string Scope
---@field aud? string Audience
---@field exp? number Expiration time (in seconds since epoch)
---@field iat? number Issued at (in seconds since epoch)

---Generate a JWT token
---@param header {alg: string, typ: string} JWT header alg: "RS256"|"HS256", typ: "JWT"
---@param payload JWTPayload JWT payload
---@param key string Signing key
---@return string|nil JWT token
M.jwt_encode = function(header, payload, key)
  local err_msg = "Failure to encode JWT: "
  local supported_alg = { "RS256", "HS256" }

  if not vim.tbl_contains(supported_alg, header.alg) then
    return Logger.error("Unsupported Algorithm: " .. header.alg)
  end
  local method = header.alg == "RS256" and "sign" or "hmac"

  -- Base64url encode the header and payload
  local header_b64 = M.base64_encode(Json.encode(header, { sort = true }):gsub("%s+", ""))
  local payload_b64 = M.base64_encode(Json.encode(payload, { sort = true }):gsub("%s+", ""))

  -- Save the signing input to a temp file
  local signing_input = header_b64 .. "." .. payload_b64
  local input_file = M.boundary.tmpname()

  if not Fs.write_file(input_file, signing_input, false, true) then
    return Logger.error(err_msg .. "failed to open temp file")
  end

  -- Save the key to a temp file
  local key_file = M.boundary.tmpname()
  if not Fs.write_file(key_file, key, false, true) then
    return Logger.error(err_msg .. "failed to write key temp file")
  end

  -- An HMAC key goes to openssl as hex, so no shell reads its quotes or dollar signs.
  local key_arg = method == "sign" and ("-sign " .. key_file)
    or ("-mac HMAC -macopt hexkey:" .. (key:gsub(".", function(c)
      return ("%02x"):format(c:byte())
    end)))

  -- Sign with OpenSSL
  local signature_file = M.boundary.tmpname()
  local cmd = ("%s dgst -sha256 %s -binary -out %s %s"):format(openssl_path(), key_arg, signature_file, input_file)

  local ret = M.boundary.execute(cmd)
  if not succeeded(ret) then return Logger.error(err_msg .. "failed to sign with OpenSSL") end

  -- Read the signature
  local signature = Fs.read_file(signature_file, true)
  if not signature then return Logger.error(err_msg .. "failed to read signature") end

  -- Clean up temp files
  M.boundary.remove(input_file)
  M.boundary.remove(key_file)
  M.boundary.remove(signature_file)

  if not signature then return Logger.error(err_msg .. "failed to read signature") end

  return signing_input .. "." .. M.base64_encode(signature)
end

return M
