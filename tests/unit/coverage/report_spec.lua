-- Unit coverage of kulala.ui.report: the request summary above the response, and the requests and assert report.
-- The responses are in-memory records; the summary and the report are written to scratch buffers.
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local REPORT = require("kulala.ui.report")
require("kulala.ui") -- loaded here, before the hermetic helper is installed for a test

describe("kulala.ui.report", function()
  local snapshot, saved_options, saved_global, saved_env
  local buffers = {}

  before_each(function()
    snapshot = assert:snapshot()
    saved_options = CONFIG.options
    CONFIG.options = vim.tbl_deep_extend("keep", vim.deepcopy(CONFIG.defaults), vim.deepcopy(CONFIG.defaults.ui))
    saved_global = vim.deepcopy(DB.global_data)
    DB.global_data.responses = {}
    DB.global_data.current_response_pos = 0
    DB.global_data.previous_response_pos = 0
    saved_env = vim.g.kulala_selected_env
    vim.g.kulala_selected_env = "staging"
    stub(vim.fn, "strftime", "Nov 14 22:13:20")
  end)

  after_each(function()
    snapshot:revert()
    CONFIG.options = saved_options
    DB.global_data = saved_global
    vim.g.kulala_selected_env = saved_env
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    buffers = {}
  end)

  -- A response record with the fields the report reads; fields replaces any default.
  local function response(fields)
    return vim.tbl_extend("force", {
      code = 200,
      method = "GET",
      url = "https://example.com/a",
      response_code = 200,
      duration = 1500000,
      time = 1700000000,
      status = true,
      buf_name = "api.http",
      line = 4,
      name = "first",
      script_pre_output = "",
      script_post_output = "",
      assert_output = { results = {} },
    }, fields or {})
  end

  local function scratch()
    local buf = vim.api.nvim_create_buf(false, true)
    table.insert(buffers, buf)
    return buf
  end

  local function lines_of(buf)
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end

  describe("set_response_summary", function()
    it("writes the request, the URL and the buffer of the current response above the body", function()
      DB.global_data.responses = {
        response { line = 3 },
        response {
          line = 4,
          code = 404,
          response_code = 404,
          status = false,
          name = "second",
          url = "https://example.com/b",
        },
      }
      DB.global_data.current_response_pos = 2
      local buf = scratch()
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "body" })

      REPORT.set_response_summary(buf)
      assert.are.same({
        "Request: 2/2  Code: 404  Duration: 1.50 ms  Time: Nov 14 22:13:20",
        "URL: GET https://example.com/b  Env: staging  Status: 404  Assert: -",
        "Buffer: api.http::4  Name: second",
        "",
        "body",
      }, lines_of(buf))
    end)

    it("writes nothing when the request summary is switched off", function()
      CONFIG.options.ui.show_request_summary = false
      DB.global_data.responses = { response() }
      DB.global_data.current_response_pos = 1
      local buf = scratch()

      REPORT.set_response_summary(buf)
      assert.are.same({ "" }, lines_of(buf))
    end)
  end)

  describe("generate_requests_report", function()
    it("answers nothing when there are no responses", function()
      assert.are.same({}, REPORT.generate_requests_report())
    end)

    it("lists each response with its asserts, the suite name once per run of asserts, and the totals", function()
      DB.global_data.responses = {
        response {
          line = 2,
          status = true,
          assert_output = {
            results = {
              { name = "Checks", status = true, message = "status ok" },
              { name = "Checks", status = false, message = "body differs\nsee diff" },
              { name = "", status = true, message = "standalone" },
            },
          },
        },
        response {
          line = 6,
          status = false,
          response_code = 500,
          assert_output = { results = { { name = "Other", status = false, message = "boom" } } },
        },
      }

      local contents = REPORT.generate_requests_report()
      local function count(text)
        local n = 0
        for _, line in ipairs(contents) do
          if line:find(text, 1, true) then n = n + 1 end
        end
        return n
      end

      assert.are.equal(1, count("Checks:"))
      assert.are.equal(1, count("Other:"))
      assert.are.equal(1, count("standalone"))
      assert.are.equal(1, count("body differs"))
      assert.is_truthy(contents[#contents]:find("Asserts%s+4%s+2%s+2%s*$"))
      assert.is_truthy(contents[#contents - 1]:find("Requests%s+2%s+1%s+1%s*$"))
    end)
  end)
end)
