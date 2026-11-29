-- End-to-end examples for proto-auth-manager.feature, the keys that act on a configuration. The Authentication Manager
-- picker needs telescope or snacks, which the test environment does not run, so the keys g, f and r are bound through the
-- functions their picker entries call. A test asserts the token the provider received and the private env file saved.
local P = require("e2e.proto_helper")
local helper = require("e2e.helper")

describe("end-to-end: Authentication Manager keys for a configuration", function()
  local server, scratch

  before_each(function()
    helper.fresh_state {}
  end)

  after_each(function()
    helper.finish(server, scratch)
    P.restore_prints()
    server, scratch = nil, nil
  end)

  local function config()
    return {
      ["Grant Type"] = "Client Credentials",
      ["Client ID"] = "client-1",
      ["Client Secret"] = "s3cret",
      ["Token URL"] = server.url("/token"),
      ["Revoke URL"] = server.url("/revoke"),
    }
  end

  ---The auth data the plugin saved for the configuration in the private env file.
  local function saved_auth()
    return P.read_json(scratch .. "/http-client.private.env.json").dev.Security.Auth["auth-id"].auth_data
  end

  -- @scenario specs/behaviours/proto-auth-manager.feature: The g, f and r keys acquire, refresh and revoke an access token
  it("g acquires a new access token for the configuration", function()
    server = P.provider {
      ["POST /token"] = P.json_route { access_token = "access-2", expires_in = 3600 },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = config(),
      auth_data = { access_token = "access-1", expires_in = 3600, acquired_at = os.time() },
    })

    -- The Authentication Manager sets the current buffer when it opens (ui/auth_manager.lua), before a key acts.
    require("kulala.db").set_current_buffer()
    require("kulala.cmd.oauth").acquire_token_manually("auth-id")

    helper.wait_for("the new access token to be saved", function()
      return saved_auth().access_token == "access-2"
    end, 10000)
    assert.are.equal("client_credentials", P.form(P.find_request(server, "POST", "/token").body).grant_type)
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The g, f and r keys acquire, refresh and revoke an access token
  it("f refreshes the access token for the configuration", function()
    server = P.provider {
      ["POST /token"] = P.json_route { access_token = "refreshed-2", expires_in = 3600 },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = config(),
      auth_data = {
        access_token = "access-1",
        refresh_token = "refresh-1",
        expires_in = 3600,
        acquired_at = os.time(),
        refresh_token_acquired_at = os.time(),
        refresh_token_expires_in = 1800,
      },
    })

    -- The Authentication Manager sets the current buffer when it opens (ui/auth_manager.lua), before a key acts.
    require("kulala.db").set_current_buffer()
    require("kulala.cmd.oauth").refresh_token_manually("auth-id")

    helper.wait_for("the refreshed access token to be saved", function()
      return saved_auth().access_token == "refreshed-2"
    end, 10000)
    assert.are.equal("refresh_token", P.form(P.find_request(server, "POST", "/token").body).grant_type)
  end)

  -- @scenario specs/behaviours/proto-auth-manager.feature: The g, f and r keys acquire, refresh and revoke an access token
  it("r revokes the access token and removes its data", function()
    server = P.provider {
      ["POST /revoke"] = { status = 200, body = "{}" },
      ["GET /api"] = { status = 200, body = "api ok" },
    }
    scratch = P.open_request(P.bearer_lines(server.url("/api")), {
      config = config(),
      auth_data = { access_token = "access-1", expires_in = 3600, acquired_at = os.time() },
    })

    local mark = P.mark()
    -- The Authentication Manager sets the current buffer when it opens (ui/auth_manager.lua), before a key acts.
    require("kulala.db").set_current_buffer()
    require("kulala.cmd.oauth").revoke_token("auth-id")

    -- The token is removed at once, and the revoke request is answered later, so the test waits for the answer.
    P.wait_message("Token revoked for config: auth-id", mark)
    assert.is_nil(saved_auth().access_token)
    assert.are.equal("access-1", P.find_request(server, "POST", "/revoke").body:match("token=([^&]*)"))
  end)
end)
