-- Integration binding for specs/behaviours/script-report.feature (SCRIPT-56, 58, 59, 61, 62, 65 and 67).
-- Real temp files, real buffers and the real Node process that runs the JavaScript scripts. The curl command is the
-- stubbed one, so nothing reaches the network.
local CMD = require("kulala.cmd")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local REPORT = require("kulala.ui.report")
local kulala = require("kulala")

local h = require("test_helper")

local function new_dir(name)
  local dir = vim.fn.tempname() .. "-" .. name
  vim.fn.mkdir(dir .. "/api", "p")
  return dir
end

local function write_lines(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

-- Every line the plugin printed, split and trimmed, in order.
local function printed(output)
  local lines = {}
  for _, entry in ipairs(output.log) do
    for _, line in ipairs(vim.split(vim.trim(entry), "\n", { plain = true })) do
      table.insert(lines, vim.trim(line))
    end
  end
  return lines
end

-- CONFIG.setup replaces the options, so every setup keeps the base options of this suite.
local function setup_config(extra)
  CONFIG.setup(vim.tbl_deep_extend("force", { default_view = "body", display_mode = "split", debug = true }, extra))
end

local function report_lines()
  return (REPORT.generate_requests_report())
end

local function has_line(lines, predicate)
  return vim.iter(lines):any(predicate)
end

local function index_of(lines, predicate)
  for i, line in ipairs(lines) do
    if predicate(line) then return i end
  end
end

describe("script output and summary in the run report, integration", function()
  local curl, system, output, dir, saved_options

  local function request_buf(lines)
    local path = dir .. "/api/test.http"
    write_lines(path, lines)
    h.create_buf(lines, path)
  end

  -- Runs the document as run-all does, then waits until the queue has finished every request it started.
  local function run_and_wait()
    DB.set_current_buffer()
    kulala.run_all()
    vim.wait(8000, function()
      return CMD.queue.total > 0 and CMD.queue.done >= CMD.queue.total
    end, 10)
    vim.wait(50)
  end

  before_each(function()
    h.delete_all_bufs()
    output = h.Output.stub()
    curl = h.Curl.stub { ["*"] = { body = "{}" } }
    system = h.System.stub({ "curl" }, {
      on_call = function(sys)
        curl.request(sys)
      end,
    })
    saved_options = CONFIG.options
    setup_config {}
    DB.global_data.responses = {}
    DB.global_data.previous_response_pos = 0
    dir = new_dir("script-report")
  end)

  after_each(function()
    h.delete_all_bufs()
    curl.reset()
    system.reset()
    output.reset()
    CONFIG.options = saved_options
    vim.fn.delete(dir, "rf")
  end)

  -- @scenario specs/behaviours/script-report.feature: Pre- and post-request script output sit under --> and <-- markers
  it("shows before under a --> marker and after under a <-- marker", function()
    request_buf {
      "< {%",
      '  client.log("before");',
      "%}",
      "GET http://localhost:3001/users",
      "",
      "> {%",
      '  client.log("after");',
      "%}",
    }

    run_and_wait()

    local lines = report_lines()
    local pre_marker = index_of(lines, function(line)
      return line:find("--> Pre-script:", 1, true) ~= nil
    end)
    local before = index_of(lines, function(line)
      return vim.trim(line) == "before"
    end)
    local post_marker = index_of(lines, function(line)
      return line:find("<-- Post-script:", 1, true) ~= nil
    end)
    local after = index_of(lines, function(line)
      return vim.trim(line) == "after"
    end)

    assert.is_truthy(pre_marker and before and post_marker and after, vim.inspect(lines))
    assert.is_true(pre_marker < before and before < post_marker and post_marker < after)
  end)

  -- @scenario specs/behaviours/script-report.feature: ui.disable_script_print_output hides the notices printed by scripts
  it("prints no notice with the text hi when disable_script_print_output is true", function()
    local lines = {
      "< {%",
      '  client.log("hi");',
      "%}",
      "GET http://localhost:3001/users",
    }

    setup_config { ui = { disable_script_print_output = true } }
    request_buf(lines)
    run_and_wait()
    assert.is_false(has_line(printed(output), function(line)
      return line:find("hi", 1, true) ~= nil
    end))

    -- control: the same script prints its notice when the setting is off
    setup_config { ui = { disable_script_print_output = false } }
    h.delete_all_bufs()
    output.reset()
    output = h.Output.stub()
    request_buf(lines)
    run_and_wait()
    assert.is_true(has_line(printed(output), function(line)
      return line == "hi"
    end))
  end)

  -- @scenario specs/behaviours/script-report.feature: Several JavaScript scripts in one phase show the output of each one, in order
  it("shows the output of both pre-request scripts, the first before the second", function()
    local one, two = dir .. "/api/one.js", dir .. "/api/two.js"
    write_lines(one, { 'client.log("one");' })
    write_lines(two, { 'client.log("two");' })

    request_buf {
      "< " .. one,
      "< " .. two,
      "GET http://localhost:3001/users",
    }

    run_and_wait()

    local lines = report_lines()
    local first, second
    for i, line in ipairs(lines) do
      if vim.trim(line) == "one" then first = first or i end
      if vim.trim(line) == "two" then second = second or i end
    end
    assert.is_truthy(first and second, vim.inspect(lines))
    assert.is_true(first < second)
  end)

  -- @scenario specs/behaviours/script-report.feature: The report lists the responses of the latest run only
  it("lists one response after a later run of one request", function()
    request_buf {
      "GET http://localhost:3001/one",
      "###",
      "GET http://localhost:3001/two",
      "###",
      "GET http://localhost:3001/three",
    }
    run_and_wait()
    assert.equal(3, #DB.global_data.responses)

    h.delete_all_bufs()
    request_buf { "GET http://localhost:3001/latest" }
    run_and_wait()

    local rows = vim
      .iter(report_lines())
      ---@param line string
      :filter(function(line)
        return line:find("http://localhost:3001/", 1, true) ~= nil
      end)
      :totable()
    assert.equal(1, #rows)
    assert.is_truthy(rows[1]:find("http://localhost:3001/latest", 1, true))
  end)

  -- @scenario specs/behaviours/script-report.feature: The report summary counts requests and asserts, in total and failed
  it("counts 3 requests in total and 1 failed, and 4 asserts in total and 1 failed", function()
    curl.stub {
      ["*"] = { body = "{}" },
      ["http://localhost:3001/fail"] = { stats = '{ "response_code": 500 }' },
    }
    request_buf {
      "GET http://localhost:3001/ok-1",
      "",
      "> {%",
      "  -- lua",
      '  assert.is_true(true, "first check")',
      '  assert.is_true(true, "second check")',
      "%}",
      "###",
      "GET http://localhost:3001/ok-2",
      "",
      "> {%",
      "  -- lua",
      '  assert.is_true(true, "third check")',
      "%}",
      "###",
      "GET http://localhost:3001/fail",
      "",
      "> {%",
      "  -- lua",
      '  assert.is_true(false, "fourth check")',
      "%}",
    }

    run_and_wait()

    local function numbers_on(label)
      ---@param line string
      local row = vim.iter(report_lines()):find(function(line)
        return line:find(label, 1, true) ~= nil
      end)
      local numbers = {}
      for n in row:gmatch("%d+") do
        table.insert(numbers, tonumber(n))
      end
      return numbers
    end

    assert.same({ 3, 2, 1 }, numbers_on("Requests"))
    assert.same({ 4, 3, 1 }, numbers_on("Asserts"))
  end)

  -- @scenario specs/behaviours/script-report.feature: The summary line shows Env, Status and Assert as success, failed or a dash
  it("shows the environment, the HTTP status code and the assert result on the summary line", function()
    vim.g.kulala_selected_env = "dev"
    local cases = {
      { response = 200, assert = nil, status = "200", shown = "-" },
      { response = 500, assert = nil, status = "500", shown = "-" },
      { response = 200, assert = true, status = "200", shown = "success" },
      { response = 200, assert = false, status = "200", shown = "failed" },
    }

    for _, case in ipairs(cases) do
      setup_config {}
      h.delete_all_bufs()
      curl.stub { ["*"] = { stats = ('{ "response_code": %d }'):format(case.response) } }
      local assert_line = case.assert == nil and "" or ('  assert.is_true(%s, "check")'):format(tostring(case.assert))
      request_buf { "GET http://localhost:3001/status", "", "> {%", "  -- lua", assert_line, "%}" }

      run_and_wait()

      local scratch = vim.api.nvim_create_buf(false, true)
      REPORT.set_response_summary(scratch)
      ---@param line string
      local summary = vim.iter(vim.api.nvim_buf_get_lines(scratch, 0, -1, false)):find(function(line)
        return line:find("Env: dev", 1, true) ~= nil
      end)

      assert.is_truthy(summary)
      assert.is_truthy(summary:find("Status: " .. case.status, 1, true))
      assert.is_truthy(summary:find("Assert: " .. case.shown, 1, true))
    end

    vim.g.kulala_selected_env = nil
  end)

  -- @scenario specs/behaviours/script-report.feature: A top-level show_request_summary setting hides the request summary
  it("hides the request summary in the output buffer when the top-level show_request_summary is false", function()
    local function summary_in_buffer()
      local buf = h.get_kulala_buf()
      return has_line(vim.api.nvim_buf_get_lines(buf, 0, -1, false), function(line)
        return line:find("Request:", 1, true) ~= nil
      end)
    end

    setup_config { show_request_summary = false }
    request_buf { "GET http://localhost:3001/users" }
    run_and_wait()
    assert.is_false(summary_in_buffer())

    -- control: with the top-level setting left out, the summary is shown
    setup_config { show_request_summary = true }
    h.delete_all_bufs()
    request_buf { "GET http://localhost:3001/users" }
    run_and_wait()
    assert.is_true(summary_in_buffer())
  end)

  -- @scenario specs/behaviours/script-report.feature: show_asserts_output on_error follows the request status, not the assert status
  it("shows the assert output for a 500 response whose asserts all pass", function()
    curl.stub { ["*"] = { stats = '{ "response_code": 500 }' } }
    setup_config { ui = { report = { show_asserts_output = "on_error" } } }
    request_buf {
      "GET http://localhost:3001/users",
      "",
      "> {%",
      "  -- lua",
      '  assert.is_true(true, "check ok")',
      "%}",
    }

    run_and_wait()

    assert.is_true(has_line(report_lines(), function(line)
      return line:find("check ok", 1, true) ~= nil
    end))
  end)
end)
