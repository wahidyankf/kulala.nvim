Feature: HTTP inspect and replay
  How the inspect view shows a request, and how replay sends the last request again.
  Each scenario opens the inspect view or replays a request and checks what is shown or sent.

  # Behaviour: HTTP-91
  Scenario: Inspect shows the method, URL, headers and body of a request
    Given the cursor is on a POST request to https://api.example.com/items
    And the request has the header "Content-Type: application/json" and the body {"a": 1}
    When the request is inspected
    Then the inspect view shows POST and the URL https://api.example.com/items
    And the inspect view shows the Content-Type header and the body {"a": 1}

  # Behaviour: HTTP-92
  Scenario: Inspect in a buffer with no request logs that none were found
    Given the buffer holds only the comment "# no requests here"
    When the request is inspected
    Then the message "No requests found in the document" is logged

  # Behaviour: HTTP-93
  Scenario: Replay sends the last request again from any buffer
    Given a GET request to https://api.example.com/status was sent from one buffer
    When replay is run from a different buffer
    Then the server receives the GET request for /status a second time

  # Behaviour: HTTP-94
  Scenario: Parsing a .http file with two requests saves one request.json file in the cache folder
    Given a .http file holds two requests
    When the file is parsed
    Then the cache folder holds one request.json file that describes the request that was parsed
