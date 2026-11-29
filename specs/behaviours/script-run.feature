Feature: Run status, replay, halting and request failures
  A run marks each request as passed or failed, and halts or continues after a failure.
  Timeouts, failed requests, large bodies and chunked responses are reported in the run view.

  # Behaviour: SCRIPT-68
  Scenario: Replay sends the last request again from any buffer
    Given the last request was sent from one buffer
    When the replay is started from a different buffer
    Then the server receives the last request again

  # Behaviour: SCRIPT-69
  Scenario Outline: An HTTP status of 400 or more marks the request as failed
    Given the server answers the request with status <status>
    When the request is sent
    Then the request is reported as <result>

    Examples:
      | status | result |
      | 399 | successful |
      | 400 | failed |
      | 500 | failed |

  # Behaviour: SCRIPT-70
  Scenario: halt_on_error on by default stops the run at the first failed request
    Given a run of three requests in which the second request fails
    And the halt_on_error setting is at its default
    When the run is started
    Then the third request is not sent

  # Behaviour: SCRIPT-71
  Scenario: halt_on_error set to false runs the remaining requests after a failure
    Given a run of three requests in which the second request fails
    And the halt_on_error setting is false
    When the run is started
    Then the third request is sent

  # Behaviour: SCRIPT-72
  Scenario: A timeout reports that the request timed out and exits with status 124
    Given a request with a timeout of 500 milliseconds to a server that answers after 2 seconds
    When the request is sent
    Then a notice reports that the request timed out after 500 milliseconds
    And the request command exits with status 124

  # Behaviour: SCRIPT-73
  Scenario: A failed request logs its URL, its line and the curl error text
    Given a request to the address http://127.0.0.1:9/ where nothing is listening
    When the request is sent
    Then an error notice shows the URL, the line of the request and the curl error text

  # Behaviour: SCRIPT-74
  Scenario: A body over ui.max_response_size shows a size notice and the path to the full body
    Given the ui.max_response_size setting is 1 kilobyte and the response body is 5 kilobytes
    When the request is sent
    Then a notice gives the size of the body
    And the notice gives the path to the full body

  # Behaviour: SCRIPT-75
  Scenario: An empty body shows No response body and points to the Verbose output
    Given the server answers with status 204 and no body
    When the request is sent
    Then the response view shows "No response body"
    And it suggests checking the Verbose output

  # Behaviour: SCRIPT-76
  Scenario: The accept chunked setting shows each chunk as it arrives
    Given a request marked to accept chunked transfer and a server that sends three chunks one second apart
    When the request is sent
    Then the first chunk is shown before the server sends the last chunk
