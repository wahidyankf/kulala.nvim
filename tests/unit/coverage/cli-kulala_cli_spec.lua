-- Unit coverage for lua/cli/kulala_cli.lua: the host reads and the init step of the command-line entry point. The
-- process entry at the end of the file runs only when the file is executed as a script, so it stays outside the unit
-- level; execute() and the run paths are covered by tests/unit/behaviours/cli-*_spec.lua.
local CLI = require("cli.kulala_cli")
local Std = require("unit.coverage.stdlib_doubles")

describe("kulala_cli host reads", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
  end)

  after_each(function()
    Std.restore()
    snapshot:revert()
  end)

  it("reads a file by opening it, and closes the handle it gets", function()
    local handle = { close = spy.new(function() end) }
    local open = Std.stub_io_open(function()
      return handle
    end)

    assert.is_true(CLI.host.file_exists("/unit/p/a.http"))
    assert.spy(open).was_called_with("/unit/p/a.http")
    assert.spy(handle.close).was_called(1)
  end)

  it("reports a file as missing when it cannot be opened", function()
    local open = Std.stub_io_open(function()
      return nil
    end)

    assert.is_false(CLI.host.file_exists("/unit/p/missing.http"))
    assert.spy(open).was_called_with("/unit/p/missing.http")
  end)

  it("tells a directory from a file with the directory test", function()
    local isdirectory = stub(vim.fn, "isdirectory", 1)

    assert.is_true(CLI.host.is_dir("/unit/p"))
    assert.stub(isdirectory).was_called_with("/unit/p")
  end)

  it("lists the files that match a pattern, as a list", function()
    local glob = stub(vim.fn, "glob", { "/unit/p/a.http", "/unit/p/b.http" })

    assert.is_same({ "/unit/p/a.http", "/unit/p/b.http" }, CLI.host.glob("/unit/p/*.http"))
    assert.stub(glob).was_called_with("/unit/p/*.http", false, true)
  end)

  it("opens a file in the editor", function()
    local edit = stub(vim.cmd, "edit")

    CLI.host.edit("/unit/p/a.http")

    assert.stub(edit).was_called_with("/unit/p/a.http")
  end)

  it("finds the project root from the .gitignore file above a path", function()
    local root = stub(vim.fs, "root", "/unit")

    assert.is_same("/unit", CLI.host.root("/unit/p/a.http"))
    assert.stub(root).was_called_with("/unit/p/a.http", ".gitignore")
  end)
end)

describe("kulala_cli init", function()
  local snapshot

  before_each(function()
    snapshot = assert:snapshot()
  end)

  after_each(function()
    Std.restore()
    snapshot:revert()
    vim.opt.rtp:remove("/unit/kulala")
    vim.opt.rtp:remove("/unit/data/nvim-treesitter")
  end)

  it("stops with a message and exit status 1 when the Kulala root is not found", function()
    stub(CLI.host, "root")
    local print_message = stub(vim, "print")
    local exit = Std.stub_os_exit(function(code)
      error({ cli_exit = code }, 0)
    end)

    local ok, err = pcall(CLI.init)

    assert.is_false(ok)
    assert.is_same({ cli_exit = 1 }, err)
    assert.stub(print_message).was_called_with("Kulala is not found. Please install Kulala.nvim")
    assert.spy(exit).was_called_with(1)
  end)

  it("puts the Kulala root on the runtime path and loads the CLI config from it", function()
    stub(CLI.host, "root", "/unit/kulala")
    stub(vim.fn, "stdpath", "/unit/data")
    local find = stub(vim.fs, "find", {})
    local load_config = Std.replace(
      _G,
      "loadfile",
      spy.new(function()
        return function()
          return { ui = { default_view = "body" } }
        end
      end)
    )

    CLI.init()

    assert.is_same("/unit/kulala", vim.opt.rtp:get()[1])
    assert.spy(load_config).was_called_with("/unit/kulala/lua/cli/config.lua")
    assert.stub(find).was_called_with("nvim-treesitter", { path = "/unit/data", type = "directory", limit = 1 })
  end)

  it("puts the nvim-treesitter folder of the data path on the runtime path when it exists", function()
    stub(CLI.host, "root", "/unit/kulala")
    stub(vim.fn, "stdpath", "/unit/data")
    stub(vim.fs, "find", { "/unit/data/nvim-treesitter" })
    Std.replace(_G, "loadfile", function()
      return nil, "no config"
    end)

    CLI.init()

    assert.is_same("/unit/data/nvim-treesitter", vim.opt.rtp:get()[1])
    assert.is_same("/unit/kulala", vim.opt.rtp:get()[2])
  end)
end)
