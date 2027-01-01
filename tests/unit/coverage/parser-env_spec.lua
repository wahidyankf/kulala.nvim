-- Plain unit spec for kulala.parser.env (coverage batch c): the environment that a VS Code workspace file supplies.
-- The file system is the doubled in-memory one; the parent-directory search is doubled to find only a workspace file.
local Config = require("kulala.config")
local D = require("unit.behaviours.doubles")
local DB = require("kulala.db")
local Env = require("kulala.parser.env")
local Fs = require("kulala.utils.fs")
local replace = require("test_helper.replace").replace

local WORKSPACE = "/ws/http/project.code-workspace"

describe("kulala.parser.env VS Code workspace variables", function()
  before_each(function()
    D.install()
    -- A plain assignment, made after the doubles are installed: D.reset() puts the real function back.
    replace(Fs, "find_file_in_parent_dirs", function(name)
      if type(name) == "function" then return name("project.code-workspace", "/ws/http") and WORKSPACE or nil end
      return nil
    end)
    Config.options.vscode_rest_client_environmentvars = true
    vim.g.kulala_selected_env = "dev"
  end)

  after_each(function()
    D.reset()
  end)

  it("reads the shared and selected variables from the workspace settings", function()
    D.files[WORKSPACE] = vim.json.encode {
      settings = {
        ["rest-client.environmentVariables"] = {
          ["$shared"] = { token = "shared-token" },
          dev = { host = "dev.test" },
        },
      },
    }

    local env = Env.get_env()

    assert.equal("dev.test", env.host)
    assert.equal("shared-token", env.token)
    assert.equal("dev.test", DB.find_unique("http_client_env").dev.host)
    assert.equal("shared-token", DB.find_unique("http_client_env_shared").token)
  end)

  it("reads nothing from a workspace file without environment variables", function()
    D.files[WORKSPACE] = vim.json.encode { folders = {} }

    local env = Env.get_env()

    assert.is_nil(env.host)
    assert.is_nil(env.token)
    assert.same({}, DB.find_unique("http_client_env"))
  end)
end)
