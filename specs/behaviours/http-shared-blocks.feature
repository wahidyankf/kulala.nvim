Feature: HTTP shared blocks
  How a Shared block passes variables, metadata, scripts and requests to the requests that follow it.
  Each scenario runs a document with a Shared block and checks what the following requests send.

  # Behaviour: HTTP-71
  Scenario: Shared variables and metadata apply to the requests that follow
    Given a document whose first block is "### Shared" and sets the variable base to https://api.example.com
    And a GET request to {{base}}/status follows it
    When the request is sent
    Then the server receives a GET request for /status on api.example.com

  # Behaviour: HTTP-72
  Scenario: A Shared each block runs its shared requests before each request
    Given a document whose first block is "### Shared each" and holds a POST request to https://api.example.com/login
    And two GET requests to https://api.example.com/status follow it
    When all requests are run
    Then the server receives a login request before each status request

  # Behaviour: HTTP-73
  Scenario Outline: Shared headers apply only when the Shared block uses NOP
    Given a Shared block that sets the header "X-Shared: yes" and <form>
    And a GET request to https://api.example.com/status follows it
    When the request is sent
    Then the GET request <outcome> the header X-Shared
    Examples:
      | form | outcome |
      | uses NOP | carries |
      | does not use NOP | does not carry |

  # Behaviour: HTTP-74
  Scenario: A Shared block with no URL runs its scripts only
    Given a Shared block with no request URL and a pre-request script that sets the variable marker to 1
    And a GET request to https://api.example.com/status follows it
    When the request is sent
    Then the script sets marker to 1 and no request is sent for the Shared block
