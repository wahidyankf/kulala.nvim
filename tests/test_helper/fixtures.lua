-- Typed builders of fixtures. It loads nothing else, so every test level can require it without side effects.
local M = {}

---A whole stored response: each field holds a blank value unless the test gives its own.
---@param fields table<string, any>
---@return Response
function M.stored_response(fields)
  ---@type Response
  local response = {
    id = "",
    name = "",
    url = "",
    method = "",
    request = { headers_tbl = {}, body = "" },
    status = false,
    code = 0,
    response_code = 0,
    duration = 0,
    time = 0,
    body = "",
    body_raw = "",
    json = {},
    filter = nil,
    headers = "",
    headers_tbl = {},
    cookies = {},
    errors = "",
    stats = "",
    script_pre_output = "",
    script_post_output = "",
    assert_output = {},
    assert_status = true,
    file = "",
    buf = 0,
    buf_name = "",
    line = 0,
  }
  for key, value in pairs(fields) do
    response[key] = value
  end
  return response
end

return M
