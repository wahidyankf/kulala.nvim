-- Integration binding for editor-api-and-import.feature.
-- The request pipeline, the buffers and the files that import and export write run on this machine. Only two processes
-- are replaced: the curl process, so no request leaves the machine, and the kulala-fmt formatter, which is installed
-- from the network and so cannot run in the test host.
local Api = require("kulala.api")
local CONFIG = require("kulala.config")
local DB = require("kulala.db")
local Fmt = require("kulala.formatter.fmt")
local Kulala = require("kulala")
local h = require("test_helper")
local replace = require("test_helper.replace").replace

vim.g.mapleader = vim.g.mapleader or "\\" -- the test helper expands <leader> in every map it reads

local real_system = vim.system
local real_check_formatter = Fmt.check_formatter
local dirs = {}

local function write_real(path, text)
  local file = assert(io.open(path, "w"))
  file:write(text)
  file:close()
end

local function read_real(path)
  local file = assert(io.open(path, "r"))
  local text = file:read("*a")
  file:close()
  return text
end

local function new_dir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  dirs[#dirs + 1] = dir
  return dir
end

local function flag_values(cmd)
  local values, previous = {}, nil
  for _, arg in ipairs(cmd) do
    if previous then values[previous] = arg end
    previous = arg
  end
  return values
end

-- Replaces the curl process: it writes the reply to the files that the command names, then reports success.
local function stub_curl(replies)
  replace(vim, "system", function(cmd, _, on_exit)
    local reply = replies[cmd[#cmd]] or replies["*"] or {}
    local flags = flag_values(cmd)
    if flags["-D"] then write_real(flags["-D"], reply.headers or "") end
    if flags["-o"] then write_real(flags["-o"], reply.body or "") end
    local result = { code = 0, signal = 0, stdout = '{ "response_code": 200 }', stderr = "" }
    if on_exit then on_exit(result) end
    return {
      wait = function()
        return result
      end,
      kill = function() end,
    }
  end)
end

-- Replaces the kulala-fmt process: it writes the converted document of its source format to a real file, and names it.
local function stub_formatter(converted, dir)
  replace(vim, "system", function(cmd)
    local from, input = cmd[#cmd - 1], cmd[#cmd]
    local out = dir .. "/converted.http"
    write_real(out, table.concat(converted[from], "\n") .. "\n")
    local result =
      { code = 0, signal = 0, stderr = "", stdout = "Converted " .. from .. " " .. input .. " to " .. out .. "\n" }
    return {
      wait = function()
        return result
      end,
      kill = function() end,
    }
  end)
end

local CONVERTED = {
  postman = { "GET https://example.test/one", "", "###", "", "POST https://example.test/two" },
  openapi = { "GET https://example.test/one", "", "###", "", "POST https://example.test/two" },
  bruno = { "GET https://example.test/one", "", "###", "", "POST https://example.test/two" },
}

local EXPORT_SOURCE = { "GET https://example.test/one", "", "###", "", "POST https://example.test/two" }

local function count_requests(lines)
  return vim
    .iter(lines)
    ---@param line string
    :filter(function(line)
      return line:match("^%u+ https?://") ~= nil
    end)
    :totable()
end

-- The request URLs that the Postman collection file at path lists, in order.
local function exported_urls(path)
  local collection = vim.json.decode(read_real(path))
  local urls = {}
  for _, group in ipairs(collection.item) do
    for _, item in ipairs(group.item) do
      table.insert(urls, item.request.url.raw or item.request.url)
    end
  end
  table.sort(urls)
  return urls
end

describe("editor API and import (integration)", function()
  before_each(function()
    h.delete_all_bufs()
    CONFIG.setup {}
    replace(Fmt, "check_formatter", function()
      return true -- the formatter's own install from the network is not run here
    end)
  end)

  after_each(function()
    vim.system = real_system
    Fmt.check_formatter = real_check_formatter
    Api.events.after_request = {}
    Api.events.after_next_request = {}
    DB.global_data.responses = {}
    h.delete_all_bufs()
    for _, dir in ipairs(dirs) do
      vim.fn.delete(dir, "rf")
    end
    dirs = {}
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: after_request callbacks receive the headers, body and response
  it("passes the headers, the body and the response of a 200 request to the after_request callback", function()
    stub_curl { ["*"] = { headers = "HTTP/1.1 200 OK\nContent-Type: text/plain\n\n", body = "hello world", code = 0 } }
    local received = {}
    Api.on("after_request", function(args)
      table.insert(received, args)
    end)
    h.create_buf({ "GET https://example.test/status" }, "test.http")

    Kulala.run()
    vim.wait(3000, function()
      return #received > 0
    end, 10)

    assert.are.equal(1, #received)
    assert.is_true(
      received[1].headers:find("Content-Type: text/plain", 1, true) ~= nil,
      vim.inspect(received[1].headers)
    )
    assert.are.equal("hello world", received[1].body)
    assert.are.equal(200, received[1].response.response_code)
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Importing a collection creates http requests
  it("imports a Postman collection into a buffer that holds two requests", function()
    local dir = new_dir()
    local input = dir .. "/collection.json"
    write_real(input, '{"info":{"name":"demo"},"item":[{"name":"one"},{"name":"two"}]}')
    stub_formatter(CONVERTED, dir)
    vim.cmd.edit(input)

    Kulala.import("postman")

    assert.are.equal(2, #count_requests(vim.api.nvim_buf_get_lines(0, 0, -1, false)))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Importing a collection creates http requests
  it("imports an OpenAPI document into a buffer that holds two requests", function()
    local dir = new_dir()
    local input = dir .. "/openapi.yaml"
    write_real(input, "openapi: 3.0.0\n")
    stub_formatter(CONVERTED, dir)
    vim.cmd.edit(input)

    Kulala.import("openapi")

    assert.are.equal(2, #count_requests(vim.api.nvim_buf_get_lines(0, 0, -1, false)))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Importing a collection creates http requests
  it("imports a Bruno collection into a buffer that holds two requests", function()
    local dir = new_dir()
    vim.fn.mkdir(dir .. "/bruno", "p")
    local input = dir .. "/bruno/collection.bruno"
    write_real(input, "meta { name: demo }\n")
    stub_formatter(CONVERTED, dir)
    vim.cmd.edit(input)

    Kulala.import("bruno")

    assert.are.equal(2, #count_requests(vim.api.nvim_buf_get_lines(0, 0, -1, false)))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Exporting writes every request to a Postman collection
  it("writes a Postman collection that lists both requests of the current buffer", function()
    local dir = new_dir()
    local input = dir .. "/api.http"
    write_real(input, table.concat(EXPORT_SOURCE, "\n") .. "\n")
    vim.cmd.edit(input)

    Kulala.export()

    assert.are.same({ "https://example.test/one", "https://example.test/two" }, exported_urls(dir .. "/api.json"))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Exporting writes every request to a Postman collection
  it("writes a Postman collection that lists both requests of the file", function()
    local dir = new_dir()
    local input = dir .. "/requests.http"
    write_real(input, table.concat(EXPORT_SOURCE, "\n") .. "\n")

    Kulala.export(input)

    assert.are.same({ "https://example.test/one", "https://example.test/two" }, exported_urls(dir .. "/requests.json"))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Exporting writes every request to a Postman collection
  it("writes a Postman collection that lists the requests of every file in the folder", function()
    local dir = new_dir()
    local folder = dir .. "/folder"
    vim.fn.mkdir(folder, "p")
    write_real(folder .. "/one.http", "GET https://example.test/one\n")
    write_real(folder .. "/two.http", "POST https://example.test/two\n")

    Kulala.export(folder)

    assert.are.same({ "https://example.test/one", "https://example.test/two" }, exported_urls(folder .. "/folder.json"))
  end)
end)
