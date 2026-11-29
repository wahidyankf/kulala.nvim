Feature: HTTP curl import
  How a curl command pasted into a buffer becomes an .http request.
  Each scenario pastes a curl command and checks the request text that the buffer then holds.

  # Behaviour: HTTP-84
  Scenario: Text that does not start with curl is not turned into a request
    Given the pasted text is "wget https://api.example.com/status"
    When the text is pasted as a request
    Then the buffer holds no new request line

  # Behaviour: HTTP-85
  Scenario: A curl -X option sets the request method
    Given the pasted text is "curl -X PATCH https://api.example.com/items/1"
    When the text is pasted as a request
    Then the buffer holds the request line "PATCH https://api.example.com/items/1"

  # Behaviour: HTTP-86
  Scenario: Curl -H headers become request headers with lower-cased names
    Given the pasted text is "curl -H 'X-Trace-Id: 42' https://api.example.com/items"
    When the text is pasted as a request
    Then the buffer holds the header "x-trace-id: 42"

  # Behaviour: HTTP-87
  Scenario: Curl -d makes the method POST with a form-urlencoded type
    Given the pasted text is "curl -d 'name=kulala' https://api.example.com/items"
    When the text is pasted as a request
    Then the buffer holds a POST request with the body name=kulala
    And the Content-Type header is application/x-www-form-urlencoded

  # Behaviour: HTTP-88
  Scenario: Curl --json sets JSON Content-Type and Accept headers
    Given the pasted text is "curl --json '{"a": 1}' https://api.example.com/items"
    When the text is pasted as a request
    Then the buffer holds the headers Content-Type application/json and Accept application/json

  # Behaviour: HTTP-89
  Scenario Outline: Curl http version flags set the HTTP version of the request
    Given the pasted text is "curl <flag> https://api.example.com/status"
    When the text is pasted as a request
    Then the request line uses <protocol>
    Examples:
      | flag | protocol |
      | --http1.1 | HTTP/1.1 |
      | --http2 | HTTP/2 |
      | --http3 | HTTP/3 |

  # Behaviour: HTTP-90
  Scenario: Pasted -b and -A become Cookie and user-agent headers
    Given the pasted text is "curl -b 'sid=abc' -A 'kulala-test/1.0' https://api.example.com/status"
    When the text is pasted as a request
    Then the buffer holds the header Cookie with sid=abc and the header user-agent with kulala-test/1.0
