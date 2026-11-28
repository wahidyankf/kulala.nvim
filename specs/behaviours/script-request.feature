Feature: Request object in pre-request and post-request scripts
  Scripts can skip or replay a request, read and change its URL, headers and body, and read request variables.
  Edits made before sending change what is sent, and the request object reports each part as the caller sees it.

  # Behaviour: SCRIPT-17
  Scenario: request.skip cancels the request before it is sent
    Given a pre-request JavaScript script that calls request.skip()
    When the request is sent
    Then the server receives no request
    And no response is shown

  # Behaviour: SCRIPT-18
  Scenario: request.replay sends the same request again
    Given a post-request script that calls request.replay() on its first run only
    When the request is sent
    Then the server receives the same request twice

  # Behaviour: SCRIPT-19
  Scenario: request.iteration gives the replay count starting at 1
    Given a post-request script that logs request.iteration and calls request.replay() on its first run only
    When the request is sent
    Then the log shows 1 and then 2

  # Behaviour: SCRIPT-20
  Scenario: A request variable set by one request is not visible to the next request
    Given request A whose pre-request script sets the request variable "id" to "7"
    When request B, whose URL uses {{id}}, is sent after request A
    Then request B keeps {{id}} unchanged in its URL

  # Behaviour: SCRIPT-21
  Scenario: request.variables get and set accept dotted paths in JavaScript
    Given a JavaScript pre-request script that calls request.variables.set with "user.id" and the value 5
    When the script logs request.variables.get with "user.id"
    Then the log shows 5

  # Behaviour: SCRIPT-22
  Scenario: request.environment.get returns the variable value or null
    Given the active environment defines base_url as "https://api.example.test"
    When a JavaScript pre-request script logs request.environment.get with "base_url" and then with "missing"
    Then the log shows https://api.example.test and then null

  # Behaviour: SCRIPT-23
  Scenario: request.body.getRaw returns the body with its {{names}} left in place
    Given a request body of {"id": "{{userId}}"}
    When a JavaScript pre-request script logs request.body.getRaw()
    Then the log shows {"id": "{{userId}}"} unchanged

  # Behaviour: SCRIPT-24
  Scenario: request.body.tryGetSubstituted fills in the variable values
    Given a request body of {"id": "{{userId}}"} and the variable userId set to 42
    When a JavaScript pre-request script logs request.body.tryGetSubstituted()
    Then the log shows the body with 42 in place of {{userId}}

  # Behaviour: SCRIPT-25
  Scenario: request.body.getComputed returns the body exactly as curl sends it
    Given a request body of {"id": "{{userId}}"} and the variable userId set to 42
    When a JavaScript pre-request script logs request.body.getComputed()
    Then the logged text is identical to the body the server receives

  # Behaviour: SCRIPT-26
  Scenario: request.headers findByName and all return header names and values
    Given a request with the headers "Accept: application/json" and "X-Id: 9"
    When a JavaScript pre-request script logs the header found by name "X-Id" and the list from request.headers.all()
    Then the log shows X-Id with value 9 and Accept with value application/json

  # Behaviour: SCRIPT-27
  Scenario: request.url shows the URL before and after its variables are filled in
    Given a request URL of {{base}}/users/{{id}} with base set to "https://api.example.test" and id set to 7
    When a JavaScript pre-request script logs request.url.getRaw() and request.url.tryGetSubstituted()
    Then the first log shows {{base}}/users/{{id}}
    And the second log shows https://api.example.test/users/7

  # Behaviour: SCRIPT-28
  Scenario: request.method() returns the HTTP method of the request
    Given a POST request
    When a JavaScript pre-request script logs request.method()
    Then the log shows POST

  # Behaviour: SCRIPT-29
  Scenario: Lua edits to the raw URL, body and headers change what is sent
    Given a Lua pre-request script that replaces the raw URL with "https://api.example.test/v2/users"
    And it replaces the raw body with "{}" and the raw headers with "X-Mode: edited"
    When the request is sent
    Then the server receives the request at /v2/users with body {} and header X-Mode set to edited

  # Behaviour: SCRIPT-30
  Scenario: A skip in a post-request script does not stop the request from being sent
    Given a post-request script that calls request.skip()
    When the request is sent
    Then the server receives the request
    And its response is shown

  # Behaviour: SCRIPT-31
  Scenario: A skipped request logs a warning that names the line where the request starts
    Given a request whose pre-request script calls request.skip()
    When the request is sent
    Then a warning notice names the line where the skipped request starts
