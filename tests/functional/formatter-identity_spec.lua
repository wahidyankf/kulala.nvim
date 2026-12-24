-- The formatter build identity that the plugin computes must equal the one scripts/fmt-identity.sh prints. Bootstrap
-- records the script's value, and the plugin checks that record against its own identity, so the two must agree.
local Fmt = require("kulala.formatter.fmt")
local Fs = require("kulala.utils.fs")

describe("kulala-fmt build identity", function()
  it("equals the value that scripts/fmt-identity.sh prints for the same checkout", function()
    local root = Fs.get_plugin_root_dir() .. "/../.."
    local handle = assert(io.popen("bash " .. root .. "/scripts/fmt-identity.sh"))
    local printed = handle:read("*a")
    handle:close()

    local identity = Fmt.build_identity()
    assert.is_string(identity)
    assert.equal(identity, vim.trim(printed))
  end)
end)
