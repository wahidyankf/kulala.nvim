-- Plain unit spec for kulala.formatter.formatter (coverage batch c): the tree-sitter HTTP formatter, driven through its
-- public M.format on scratch buffers. The formatter process is a double that echoes what it is sent, and the editor's
-- tree-sitter parser runs without injection queries (no file is read).
local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local FORMATTER = require("kulala.formatter.formatter")
local Logger = require("kulala.logger")

local real_get_parser = vim.treesitter.get_parser
local NO_INJECTIONS = {}
for _, lang in ipairs { "comment", "graphql", "javascript", "json", "kulala_http", "lua", "xml" } do
  pcall(vim.treesitter.language.add, lang)
  NO_INJECTIONS[lang] = ""
end

local restores = {}

-- Replaces one field for the test that follows; restore_all() puts every replaced field back.
local function swap(owner, key, value)
  table.insert(restores, { owner = owner, key = key, value = rawget(owner, key) })
  rawset(owner, key, value)
end

local function restore_all()
  for i = #restores, 1, -1 do
    rawset(restores[i].owner, restores[i].key, restores[i].value)
  end
  restores = {}
end

-- Formats a whole scratch buffer holding the lines, and returns the text of the one edit that replaces it.
local function format_text(lines, formatter)
  local buf = vim.api.nvim_create_buf(false, true)
  D.bufs[#D.bufs + 1] = buf
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "http"
  local edits = (formatter or FORMATTER).format(buf)
  return edits[1].newText
end

describe("kulala.formatter.formatter HTTP formatting", function()
  local jobs, sent

  before_each(function()
    D.install()
    jobs, sent = {}, {}
    swap(vim.treesitter, "get_parser", function(bufnr, lang, opts)
      return real_get_parser(bufnr, lang, vim.tbl_extend("force", opts or {}, { injections = NO_INJECTIONS }))
    end)
    swap(vim.fn, "jobstart", function(_, opts)
      local id = #jobs + 1
      jobs[id] = opts
      return id
    end)
    swap(vim.fn, "jobstop", function() end)
    swap(vim.fn, "chansend", function(id, text)
      table.insert(sent, text)
      if #sent == 1 then error("the formatter process is gone") end
      jobs[id].on_stdout(id, vim.split(text, "\n", { plain = true }), "stdout")
      return #text
    end)
    -- A script formatter (prettier, stylua) is a process: it hands back its input with a semicolon after each
    -- statement.
    local curl = vim.system
    swap(vim, "system", function(cmd, opts, on_exit)
      if cmd[1] ~= "curl" then
        local text = type(opts.stdin) == "string" and opts.stdin or ""
        local result = { code = 0, signal = 0, stdout = (text:gsub("([^;%s])(%s*)$", "%1;%2")), stderr = "" }
        if on_exit then on_exit(result) end
        return {
          wait = function()
            return result
          end,
        }
      end
      return curl(cmd, opts, on_exit)
    end)
  end)

  after_each(function()
    restore_all()
    D.reset()
  end)

  it("keeps the comments that come before a request and a comment after another comment", function()
    local text = format_text {
      "# @name first",
      "# a note about the first request",
      "# another note",
      "GET https://example.test/items",
      "###",
      "# before the second request",
      "# @name second",
      "GET https://example.test/other",
    }

    assert.truthy(text:find("# a note about the first request", 1, true))
    assert.truthy(text:find("# another note", 1, true))
    assert.truthy(text:find("# before the second request", 1, true))
  end)

  it("formats a command with inline variables and a URL with a fragment", function()
    local text = format_text {
      "GET https://example.test/items?a=1&b=2&c=3&d=4&e=5#top",
      "###",
      "run #first (@a=1, @b = 2)",
    }

    assert.truthy(text:find("#top", 1, true))
    assert.truthy(text:find("@b=2", 1, true))
  end)

  it("keeps a form body whole when split_params is off", function()
    -- the formatter reads lsp.formatter at each use, so the option is set for this test and put back after it
    local options = Config.options.lsp.formatter
    local saved = options.split_params
    options.split_params = false
    local ok, text = pcall(format_text, {
      "POST https://example.test/form",
      "Content-Type: application/x-www-form-urlencoded",
      "",
      "a=1&b=2",
    })
    options.split_params = saved

    assert.is_true(ok, text)
    assert.truthy(text:find("a=1&b=2", 1, true))
  end)

  it("formats a form body and a multipart body", function()
    local text = format_text {
      "POST https://example.test/form",
      "Content-Type: application/x-www-form-urlencoded",
      "",
      "a=1&b=2",
      "###",
      "POST https://example.test/upload",
      "Content-Type: multipart/form-data; boundary=XB",
      "",
      "--XB",
      'Content-Disposition: form-data; name="field"',
      "",
      "value",
      "--XB--",
    }

    assert.truthy(text:find("a=1", 1, true))
    assert.truthy(text:find('name="field"', 1, true))
    assert.truthy(text:find("value", 1, true))
  end)

  it("formats scripts, external bodies and redirects given as paths", function()
    local text = format_text {
      "< ./pre.js",
      "POST https://example.test/upload",
      "Content-Type: application/json",
      "",
      "< ./payload.json",
      "###",
      "GET https://example.test/out",
      "",
      "> ./handler.js",
      "###",
      "GET https://example.test/out2",
      "",
      ">> ./out.json",
    }

    assert.truthy(text:find("< ./pre.js", 1, true))
    assert.truthy(text:find("< ./payload.json", 1, true))
    assert.truthy(text:find("> ./handler.js", 1, true))
    assert.truthy(text:find(">> ./out.json", 1, true))
  end)

  it("formats a JSON body through the formatter after its first write is refused", function()
    local text = format_text {
      "POST https://example.test/items",
      "Content-Type: application/json",
      "",
      '{"b":1,"a":"{{x}}"}',
    }

    assert.truthy(text:find('"b": 1', 1, true) or text:find('"b":1', 1, true))
    assert.equal(2, #sent)
  end)

  it("reports a JSON body error at the line the body starts on, counted from one", function()
    local errors = {}
    swap(Logger, "error", function(message)
      table.insert(errors, message)
    end)
    swap(vim.fn, "chansend", function(id, text)
      table.insert(sent, text)
      jobs[id].on_stderr(id, { "parse error" }, "stderr")
      return #text
    end)

    local buf = vim.api.nvim_create_buf(false, true)
    D.bufs[#D.bufs + 1] = buf
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "### first",
      "POST https://example.test/items",
      "Content-Type: application/json",
      "",
      '{"b":1}',
    })
    vim.bo[buf].filetype = "http"
    FORMATTER.format(buf)

    assert.equal(1, #errors)
    assert.truthy(errors[1]:find("at line 5", 1, true), errors[1])
  end)
end)
