Feature: Running a request and reading its result
  Describes what the user sees in the response and the log when a request is run from a buffer.
  Each scenario states one outcome of running a request.

  # Behaviour: PROTO-12
  Scenario: Verbose output shows the curl trace and the payload that was sent
    Given verbose output is turned on
    And a POST request with the JSON body {"name": "world"}
    When the request is run
    Then the output shows the curl -v trace of the exchange
    And the output has a "> Payload:" section with the body {"name": "world"}

  # Behaviour: PROTO-15
  Scenario: A request that times out shows the timeout in milliseconds
    Given request_timeout is 1000
    And the server does not answer the request
    When the request is run
    Then the response shows "Request timed out (1000 ms)"

  # Behaviour: PROTO-16
  Scenario: A failed request logs its URL and the line where it starts
    Given a request to "https://localhost:9/fail" on line 12 of the buffer
    When the request fails
    Then the log shows "Errors in request https://localhost:9/fail at line: 12"

  # Behaviour: PROTO-16
  Scenario: A successful GET writes no error log
    Given a GET request to a server that answers with status 200
    When the request is run
    Then the log has no "Errors in request" error

  # Behaviour: PROTO-17
  Scenario Outline: halt_on_error decides whether the requests after a failure still run
    Given halt_on_error is <halt>
    And a buffer with a request that fails followed by a second request
    When all the requests in the buffer are run
    Then <result>

    Examples:
      | halt  | result                                               |
      | true  | the second request is not sent                       |
      | false | the second request is sent and its response is shown |

  # Behaviour: PROTO-18
  Scenario Outline: A status of 400 or higher marks the response as failed
    Given the server answers the request with status <status>
    When the request is run
    Then the response is marked as <marking>

    Examples:
      | status | marking    |
      | 399    | successful |
      | 400    | failed     |

  # Behaviour: PROTO-19
  Scenario: A response body over the size limit shows a notice and the file path
    Given the response body is larger than the ui.max_response_size limit
    When the request is run
    Then the response shows a notice that the body is too large
    And the notice gives the path of the file that holds the body

  # Behaviour: PROTO-20
  Scenario: An empty response body shows a hint to check the verbose output
    Given the server answers the request with an empty body
    When the request is run
    Then the response shows "No response body (check Verbose output)"

  # Behaviour: PROTO-21
  Scenario: Chunked response lines appear in the buffer as they arrive
    Given the server sends the response body in three chunks with a pause between each chunk
    When the request is run
    Then the first chunk is shown before the last chunk arrives

  # Behaviour: PROTO-22
  Scenario: A before_request script that returns false stops the request from being sent
    Given a before_request script that returns false
    When the request is run
    Then the server receives no request
    And no response is shown

  # Behaviour: PROTO-23
  Scenario: A request that cannot be parsed logs a warning
    Given a request block with the request line "GET"
    When the request is run
    Then a warning says the request could not be parsed

  # Behaviour: PROTO-24
  Scenario: Running on a line that holds no request logs an error
    Given the cursor is on a line outside every request block
    When the request is run
    Then an error is logged
    And nothing is sent to the server
