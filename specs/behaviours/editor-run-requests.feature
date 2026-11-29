Feature: Sending requests from an http buffer
  Covers the commands that send requests from an http buffer and the progress shown while they run.
  Each scenario names one send action and what the user sees, receives or waits for.

  # Behaviour: EDITOR-01
  Scenario: Result window opens by itself after a request run
    Given an http buffer holds a GET request to a local test server
    When the user runs the request
    Then the result window opens without any further key press

  # Behaviour: EDITOR-02
  Scenario: Running the request under the cursor shows its response
    Given the cursor is on a GET request to a local test server that answers 200 with the body hello
    When the user runs the request under the cursor
    Then the result window shows status 200 and the body hello

  # Behaviour: EDITOR-03
  Scenario: Running all requests in the buffer shows the response of the last one
    Given an http buffer holds requests named first, second and third in that order
    When the user runs all requests in the buffer
    Then the result window shows the response of the third request

  # Behaviour: EDITOR-04
  Scenario: Running a visual selection sends each request inside it
    Given an http buffer holds the requests GET /first, GET /second and GET /third
    And the selected lines cover the requests GET /first and GET /second
    When the user runs the selected lines
    Then the server receives GET /first and GET /second
    And the server receives no GET /third

  # Behaviour: EDITOR-05
  Scenario Outline: Replay sends the last request again or warns when there is none
    Given <history>
    When the user replays the last request
    Then <outcome>

    Examples:
      | history | outcome |
      | the user has run a GET /first request to a local test server | the server receives GET /first a second time |
      | no request has run in this Neovim session | a warning "No request to replay" appears and nothing is sent |

  # Behaviour: EDITOR-44
  Scenario Outline: Send keys on a request line send that request
    Given the cursor is on the request GET /ping in an http buffer
    When the user presses <key>
    Then the server receives GET /ping

    Examples:
      | key |
      | s |
      | Enter |

  # Behaviour: EDITOR-49
  # Exemption(e2e): Shift-Enter sends a message over a live WebSocket, which needs the websocat binary that the pinned toolset does not install, so no socket is opened; alternative-proof: tests/functional/behaviours/editor-run-requests_spec.lua
  @e2e-exempt
  Scenario: Shift-Enter sends a message over an open WebSocket
    Given a WebSocket connection to a local test server is open
    And the result window shows that connection
    When the user presses Shift-Enter on a message line in the result window
    Then the server receives that message over the WebSocket connection

  # Behaviour: EDITOR-50
  Scenario Outline: Ctrl-c in the result window stops running work or closes a WebSocket
    Given <state>
    When the user presses Ctrl-c in the result window
    Then <outcome>

    Examples:
      | state | outcome |
      | a request is still running | the running request is cancelled |
      | a WebSocket connection is open | the WebSocket connection is closed |

  # Behaviour: EDITOR-83
  Scenario: Footer counts finished requests while a run is in progress
    Given a run of three requests has one request finished
    When the user looks at the footer of the result window
    Then the footer reads "Running.. 1/3"
    And the footer shows a hint to press Ctrl-c
