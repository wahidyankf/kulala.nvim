Feature: WebSocket connections
  Describes opening, using and closing a WebSocket connection from a WS request.
  Each scenario states what the server receives or what the buffer shows.

  # Behaviour: PROTO-46
  # Exemption(e2e): A WS request opens its connection through the websocat binary, which the pinned toolset does not install, so no socket reaches the echo server and no first message is sent; alternative-proof: tests/functional/websockets_spec.lua
  @e2e-exempt
  Scenario: A WS request opens a connection and sends its body first
    Given a WS request to "wss://echo.example.com" with the body {"name": "world"}
    When the request is run
    Then a connection to "wss://echo.example.com" is opened
    And the first message the server receives is {"name": "world"}

  # Behaviour: PROTO-47
  # Exemption(e2e): A received message is shown with an arrow prefix only after the websocat binary holds a live connection, and the pinned toolset does not install websocat; alternative-proof: tests/functional/websockets_spec.lua
  @e2e-exempt
  Scenario: A received message is shown with an arrow prefix
    Given an open WebSocket connection
    When the server sends the message "hello"
    Then the buffer shows the line "=> hello"

  # Behaviour: PROTO-48
  # Exemption(e2e): Enter or Shift-Enter sends a message over a WebSocket that the websocat binary opened, and the pinned toolset does not install websocat to open one; alternative-proof: tests/functional/behaviours/proto-websocket_spec.lua
  @e2e-exempt
  Scenario Outline: Enter or Shift-Enter sends the message in the buffer
    Given an open WebSocket connection
    And the message "ping" is <position> in the buffer
    When the user presses <key>
    Then the server receives the message "ping"

    Examples:
      | key         | position                |
      | Enter       | on the current line     |
      | Shift-Enter | in the visual selection |

  # Behaviour: PROTO-49
  # Exemption(e2e): Ctrl-C closes a WebSocket that the websocat binary opened, and the pinned toolset does not install websocat, so no connection exists to close; alternative-proof: tests/functional/behaviours/proto-websocket_spec.lua
  @e2e-exempt
  Scenario: Ctrl-C closes the WebSocket connection
    Given an open WebSocket connection
    When the user presses Ctrl-C
    Then the connection is closed

  # Behaviour: PROTO-50
  # Exemption(e2e): The closed-connection row needs a server to close a WebSocket that the websocat binary opened, and the pinned toolset does not install websocat; alternative-proof: tests/functional/behaviours/proto-websocket_spec.lua
  @e2e-exempt
  Scenario: A closed connection shows Connection closed with code -1
    Given an open WebSocket connection
    When the server closes the connection
    Then the buffer shows "Connection closed"
    And the buffer shows "Code: -1"

  # Behaviour: PROTO-51
  # Exemption(e2e): The connection error comes from the websocat binary failing to reach an unreachable host, and the pinned toolset does not install websocat to make that attempt; alternative-proof: tests/functional/behaviours/proto-websocket_spec.lua
  @e2e-exempt
  Scenario: A connection error shows an error connecting to the WebSocket
    Given the host "unreachable.example.com" refuses WebSocket connections
    When a WS request to "wss://unreachable.example.com" is run
    Then the message area shows "Error connecting to WS"

  # Behaviour: PROTO-52
  Scenario: A missing websocat logs a command not found message
    Given websocat is not installed
    When a WS request is run
    Then the log shows "Websocat command not found"

  # Behaviour: PROTO-53
  # Exemption(e2e): A new WS request closes the first websocat connection and opens another, and the pinned toolset does not install websocat to hold the first connection open; alternative-proof: tests/functional/behaviours/proto-websocket_spec.lua
  @e2e-exempt
  Scenario: A new WS request closes the connection that is already open
    Given an open WebSocket connection to "wss://echo.example.com"
    When a WS request to "wss://echo.example.com/other" is run
    Then the first connection is closed
    And a new connection to "wss://echo.example.com/other" is opened

  # Behaviour: PROTO-54
  Scenario: Sending a message with no open connection does nothing and shows nothing
    Given no WebSocket connection is open
    And the message "ping" is on the current line
    When the user presses Enter
    Then no message is sent
    And no message is shown in the buffer
