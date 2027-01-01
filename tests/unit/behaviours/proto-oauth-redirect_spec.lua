-- Unit binding for proto-oauth-redirect.feature.
-- Hermetic: the listener socket is a fake that records the port it binds and the bytes it writes, so no port is opened.
-- The test plays the browser by calling the connection and read callbacks the module registers.
local CONFIG = require("kulala.config")
local D = require("unit.behaviours.doubles")

local ENV_PATH = "/ws/http/http-client.env.json"
local PRIVATE_PATH = "/ws/http/http-client.private.env.json"

-- Creates the socket factory for one test. A port in taken fails to bind, as a port in use does.
local function fake_net(taken)
  local net = { sockets = {} }

  local function socket()
    local s = { written = {}, binds = {} }
    function s.bind(self, host, port)
      table.insert(net.sockets, self)
      self.host, self.port = host, port
      if taken[port] then return nil, "EADDRINUSE" end
      return true
    end
    function s.listen(self, _, on_connection)
      self.listening = true
      self.on_connection = on_connection
      return true
    end
    function s.getsockname(self)
      return { ip = self.host, port = self.port }
    end
    function s.accept(self, client)
      self.accepted = client
      return true
    end
    function s.read_start(self, on_read)
      self.on_read = on_read
    end
    function s.write(self, data)
      table.insert(self.written, data)
      return true
    end
    function s.shutdown() end
    function s.close() end
    return s
  end

  stub(vim.uv, "new_tcp", socket)
  return net
end

-- True once the stored auth data holds the code: the redirect is handled by a callback that runs on the event loop.
local function code_stored(code)
  return vim.wait(1000, function()
    return (D.files[PRIVATE_PATH] or ""):find(code, 1, true) ~= nil
  end, 5)
end

-- Connects a browser to the listener and sends one request line; returns the response body the browser receives.
local function browser_request(net, request_target)
  ---@param s kulala.test.Socket
  local server = vim.iter(net.sockets):find(function(s)
    return s.on_connection ~= nil
  end)
  server.on_connection(nil)
  local client = server.accepted
  client.on_read(nil, "GET " .. request_target .. " HTTP/1.1\r\nHost: localhost\r\n\r\n")
  local response = client.written[1] or ""
  return response:match("\r\n\r\n(.*)$") or response
end

local function messages_with(fragment)
  return vim
    .iter(D.messages)
    ---@param message string
    :filter(function(message)
      return message:find(fragment, 1, true) ~= nil
    end)
    :totable()
end

local function set_redirect(redirect_url)
  D.files[ENV_PATH] = vim.json.encode {
    dev = {
      Security = {
        Auth = {
          ["auth-id"] = {
            Type = "OAuth2",
            ["Grant Type"] = "Authorization Code",
            ["Client ID"] = "client-id",
            ["Redirect URL"] = redirect_url,
            ["Auth URL"] = "https://auth.example.com/authorize",
            ["Token URL"] = "https://auth.example.com/token",
          },
        },
      },
    },
  }
  D.files[PRIVATE_PATH] = vim.json.encode { dev = {} }
  vim.g.kulala_selected_env = "dev"
end

describe("OAuth redirect listener on localhost (unit)", function()
  local snapshot, Oauth

  before_each(function()
    snapshot = assert:snapshot()
    D.install()
    CONFIG.get().initialized = true
    package.loaded["kulala.cmd.oauth"] = nil
    Oauth = require("kulala.cmd.oauth")
  end)

  after_each(function()
    snapshot:revert()
    D.reset()
    package.loaded["kulala.cmd.oauth"] = nil
  end)

  local PORT_CASES = {
    { url = "http://localhost:1234/cb", port = 1234, taken = false },
    { url = "http://localhost:1234/cb", port = 1234, taken = true },
  }

  for _, case in ipairs(PORT_CASES) do
    -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener binds to the Redirect URL port or to 8080
    it(
      "listens on 127.0.0.1 port "
        .. case.port
        .. " for "
        .. case.url
        .. (case.taken and " when the port is taken" or "")
        .. " or warns",
      function()
        local taken = case.taken and { [case.port] = true } or {}
        local net = fake_net(taken)
        set_redirect(case.url)

        Oauth.receive_code("auth-id")

        local socket = net.sockets[1]
        assert.is_not_nil(socket, vim.inspect(D.messages))
        assert.equal("127.0.0.1", socket.host)
        assert.equal(case.port, socket.port)
        if case.taken then
          assert.is_nil(socket.listening)
          assert.is_true(#messages_with("failed to bind on 127.0.0.1:" .. case.port) > 0, vim.inspect(D.messages))
        else
          assert.is_true(socket.listening)
          assert.is_true(
            #messages_with("Server listening for code/token on 127.0.0.1:" .. case.port) > 0,
            vim.inspect(D.messages)
          )
        end
      end
    )
  end

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener binds to 8080 when the Redirect URL has no port
  it("listens on 127.0.0.1 port 8080 when the Redirect URL has no port, and accepts a redirect there", function()
    local net = fake_net {}
    set_redirect("http://localhost/cb")

    Oauth.receive_code("auth-id")

    local socket = net.sockets[1]
    assert.is_not_nil(socket, vim.inspect(D.messages))
    assert.equal("127.0.0.1", socket.host)
    assert.equal(8080, socket.port)
    assert.is_true(socket.listening)
    assert.is_true(#messages_with("Server listening for code/token on 127.0.0.1:8080") > 0, vim.inspect(D.messages))
    assert.equal("OK\n", browser_request(net, "/cb?state=xyz"))
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect listener reports port 8080 as taken when the Redirect URL has no port
  it("reports port 8080 as taken when the Redirect URL has no port", function()
    local net = fake_net { [8080] = true }
    set_redirect("http://localhost/cb")

    Oauth.receive_code("auth-id")

    local socket = net.sockets[1]
    assert.is_not_nil(socket, vim.inspect(D.messages))
    assert.equal("127.0.0.1", socket.host)
    assert.equal(8080, socket.port)
    assert.is_nil(socket.listening)
    assert.is_true(#messages_with("failed to bind on 127.0.0.1:8080") > 0, vim.inspect(D.messages))
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect page passes on a token or says none was found
  it("serves a page that passes the fragment on to the listener when it has an access token", function()
    local net = fake_net {}
    set_redirect("http://localhost:1234/cb")
    Oauth.receive_code("auth-id")
    local page = browser_request(net, "/")

    assert.is_true(page:find("fragment.includes('access_token=')", 1, true) ~= nil, page)
    assert.is_true(page:find("window.location.href = '\\/?' + fragment", 1, true) ~= nil, page)
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: The redirect page passes on a token or says none was found
  it("serves a page that says no access token was found when the URL has no fragment", function()
    local net = fake_net {}
    set_redirect("http://localhost:1234/cb")
    Oauth.receive_code("auth-id")
    local page = browser_request(net, "/")

    assert.is_true(page:find("No access token found in URL fragment.", 1, true) ~= nil, page)
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: A redirect with a code is confirmed and any other redirect gets OK
  it("answers a redirect that carries a code with the confirmation text", function()
    local net = fake_net {}
    set_redirect("http://localhost:1234/cb")
    Oauth.receive_code("auth-id")

    local body = browser_request(net, "/cb?code=abc123")

    assert.is_true(code_stored("abc123"))
    assert.equal("Code/Token received.  You can close the browser now.\n", body)
  end)

  -- @scenario specs/behaviours/proto-oauth-redirect.feature: A redirect with a code is confirmed and any other redirect gets OK
  it("answers any other redirect with OK", function()
    local net = fake_net {}
    set_redirect("http://localhost:1234/cb")
    Oauth.receive_code("auth-id")

    local body = browser_request(net, "/cb?state=xyz")

    assert.equal("OK\n", body)
  end)
end)
