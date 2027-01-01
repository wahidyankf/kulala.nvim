-- End-to-end examples for specs/behaviours/editor-api-and-import.feature: the GraphQL schema download and the
-- after_next_request callbacks. Requests go through the real curl to a loopback server, and the schema is a real file
-- written next to the http file.
local Api = require("kulala.api")
local CMD = require("kulala.cmd")
local DB = require("kulala.db")
local cli = require("e2e.cli_helper")
local helper = require("e2e.helper")
local kulala = require("kulala")

local SCHEMA = '{"data":{"__schema":{"types":[{"name":"Query"}]}}}'

-- Runs a short Lua probe in a child Neovim process with the plugin on its runtime path, as a shell runs a script, and
-- returns what the child printed. The child is the real plugin, so the messages are the ones a user reads.
local function run_child_probe(body, args)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local probe = dir .. "/probe.lua"
  vim.fn.writefile(
    vim.split("local root = _G.arg[1]\nvim.opt.rtp:prepend(root)\n" .. body, "\n", { plain = true }),
    probe
  )
  local ROOT = vim.fn.fnamemodify(cli.CLI, ":h:h:h")
  local argv = { ROOT }
  vim.list_extend(argv, args or {})
  local result = cli.run(argv, { cli = probe })
  cli.cleanup(dir)
  assert.are.equal(0, result.code, result.text)
  return result.text
end

describe("end-to-end: GraphQL schema download and after_next_request callbacks", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    if server then server.stop() end
    helper.finish(nil, scratch)
    server, scratch = nil, nil
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: The g key downloads the GraphQL schema next to the http file
  it("downloads the schema into the folder of the http file when g is pressed on the GraphQL request", function()
    server = helper.start_server {
      ["POST /graphql"] = { status = 200, headers = { ["Content-Type"] = "application/json" }, body = SCHEMA },
    }
    helper.fresh_state { global_keymaps = true }
    scratch = helper.open_http_file { "GRAPHQL " .. server.url("/graphql"), "", "query Query { __typename }" }

    -- the download key is one of the global keys, so the test presses the key the keymap really has
    ---@param m vim.api.keyset.get_keymap
    local map = vim.iter(vim.api.nvim_buf_get_keymap(0, "n")):find(function(m)
      return m.desc == "Download GraphQL schema"
    end)
    assert.is_not_nil(map, "the http buffer has no Download GraphQL schema keymap")
    vim.api.nvim_feedkeys(map.lhs, "mx", false)

    helper.wait_for("the schema file", function()
      return #vim.fn.glob(scratch .. "/*.graphql-schema.json", false, true) == 1
        and vim.fn.getfsize(vim.fn.glob(scratch .. "/*.graphql-schema.json", false, true)[1]) > 0
    end)
    local file = vim.fn.glob(scratch .. "/*.graphql-schema.json", false, true)[1]
    assert.are.equal(SCHEMA, table.concat(vim.fn.readfile(file), "\n"))
    assert.are.equal("POST", server.requests[1].method)
    assert.is_truthy(server.requests[1].body:find("__schema", 1, true))
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: after_next_request callbacks run for one request only
  it("runs an after_next_request callback for the first request only", function()
    server = helper.start_server {
      ["GET /one"] = { status = 200, body = "body-one" },
      ["GET /two"] = { status = 200, body = "body-two" },
    }
    scratch = helper.open_http_file {
      "### one",
      "GET " .. server.url("/one"),
      "",
      "### two",
      "GET " .. server.url("/two"),
    }
    local calls = {}
    Api.on("after_next_request", function(...)
      calls[#calls + 1] = { ... }
    end)

    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local before = #DB.global_data.responses
    kulala.run()
    helper.wait_for_response(before)
    assert.are.equal(1, #calls)

    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    kulala.run()
    helper.wait_for("the second response", function()
      return #DB.global_data.responses > before + 1 and CMD.queue.status ~= "running"
    end)

    assert.are.equal(2, #server.requests)
    assert.are.equal(1, #calls)
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: An unknown event name logs an Invalid event name error
  it("logs Invalid event name: bogus when a callback is registered for an unknown event", function()
    local text = run_child_probe([[
require("kulala.config").setup({})
require("kulala.api").on("bogus", function() end)
]])

    assert.is_truthy(text:find("Invalid event name: bogus", 1, true), text)
  end)

  -- @scenario specs/behaviours/editor-api-and-import.feature: Version command shows the Kulala and Neovim versions
  it("shows the Kulala version and the Neovim version", function()
    local text = run_child_probe([[
require("kulala.config").setup({})
require("kulala").version()
]])

    local version = vim.version()
    assert.is_truthy(text:find("Kulala version: " .. require("kulala.globals").VERSION, 1, true), text)
    assert.is_truthy(text:find(("NVIM v%d.%d.%d"):format(version.major, version.minor, version.patch), 1, true), text)
  end)
end)
