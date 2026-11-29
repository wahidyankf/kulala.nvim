-- Plain unit spec for the server of kulala.cmd.tcp (coverage batch c). The libuv TCP handles are doubled in
-- memory, so no socket is opened. The fake handles record what the server binds, writes and closes.
local Logger = require("kulala.logger")
local Tcp = require("kulala.cmd.tcp")

describe("kulala.cmd.tcp server", function()
  local handles, state, snapshot

  local function new_handle()
    local handle = {}
    function handle.bind(_, host, port)
      state.bound = { host, port }
      return true
    end
    function handle.listen(_, _, on_connection)
      state.on_connection = on_connection
      return state.listen_ok ~= false, state.listen_err
    end
    function handle.accept(_, client)
      state.accepted = client
    end
    function handle.getsockname()
      return state.socket
    end
    function handle.read_start(_, on_read)
      state.on_read = on_read
    end
    function handle.write(_, data)
      table.insert(state.written, data)
    end
    function handle.shutdown() end
    function handle.close()
      state.closed = true
    end
    table.insert(handles, handle)
    return handle
  end

  before_each(function()
    snapshot = assert:snapshot()
    handles = {}
    state = { written = {}, listen_ok = true, socket = { ip = "127.0.0.1", port = 8080 } }
    stub(vim.uv, "new_tcp", new_handle)
    stub(Logger, "info", function() end)
    stub(Logger, "warn", function() end)
  end)

  after_each(function()
    snapshot:revert()
    Tcp.server.server = nil
  end)

  it("warns and stops when the listen call fails", function()
    state.listen_ok, state.listen_err = false, "EACCES"
    local warnings = {}
    stub(Logger, "warn", function(message)
      table.insert(warnings, message)
    end)

    assert.is_nil(Tcp.server:run("127.0.0.1", 8080, function() end))
    assert.same({ "TCP server failed to listen on 127.0.0.1:8080 (EACCES)" }, warnings)
    assert.is_nil(Tcp.server.server)
  end)

  it("warns and stops when the bound socket cannot be read", function()
    state.socket = nil
    local warnings = {}
    stub(Logger, "warn", function(message)
      table.insert(warnings, message)
    end)

    assert.is_nil(Tcp.server:run("127.0.0.1", 8080, function() end))
    assert.same({ "TCP server failed to get socket on 127.0.0.1:8080" }, warnings)
  end)

  it("answers a plain GET of the root with the redirect page and closes the connection", function()
    assert.equal(Tcp.server, Tcp.server:run("127.0.0.1", 8080, function() end))
    assert.same({ "127.0.0.1", 8080 }, state.bound)

    state.on_connection(nil)
    state.on_read(nil, "GET / HTTP/1.1\r\nHost: localhost\r\n\r\n")

    assert.equal(1, #state.written)
    assert.truthy(state.written[1]:find("HTTP/1.1 200 OK", 1, true))
    assert.truthy(state.written[1]:find("Processing authentication...", 1, true))
    assert.is_true(state.closed)
  end)
end)
