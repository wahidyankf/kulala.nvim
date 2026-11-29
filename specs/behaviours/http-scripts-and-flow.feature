Feature: HTTP scripts and request flow
  How delay tags, pre-request scripts, post-request scripts and skip calls change when a request is sent.
  Each scenario checks the timing, the script effect or the skipped send that the server or a later request sees.

  # Behaviour: HTTP-65
  Scenario: A delay tag waits before the request is sent
    Given a GET request to https://api.example.com/status with the tag "# @delay 500"
    When the request is sent
    Then the server receives the request at least 500 milliseconds after the send starts

  # Behaviour: HTTP-68
  Scenario Outline: A pre-request script runs before the request is sent
    Given a pre-request script from <source> sets the header X-Stage to pre
    And a GET request to https://api.example.com/status
    When the request is sent
    Then the server receives the header "X-Stage: pre"
    Examples:
      | source |
      | a file |
      | an inline block |

  # Behaviour: HTTP-69
  Scenario: A post-request script runs after the response arrives
    Given a post-request script that stores the response status in the variable lastStatus
    And a GET request to https://api.example.com/status
    And a later POST request with the body "{{lastStatus}}"
    When the two requests are run in order
    Then the later request sends the body 200

  # Behaviour: HTTP-70
  Scenario: A request.skip call in a pre-request script stops that request
    Given a pre-request script that calls request.skip()
    And a GET request to https://api.example.com/status
    When the request is run
    Then the request is not sent to the server
