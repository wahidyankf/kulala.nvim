Feature: Client script API for output, globals and flow control
  Scripts use the client object to print messages, keep values between requests, and stop early.
  Lua and JavaScript scripts share these calls, and the output format for each language is stated.

  # Behaviour: SCRIPT-09
  Scenario: client.log prints its text to Script Output and as a notice
    Given a JavaScript script that calls client.log with "hello"
    When the request is sent
    Then "hello" appears in Script Output
    And "hello" also appears as a notice

  # Behaviour: SCRIPT-10
  Scenario: Lua client.log prints inspected values, so a string is shown in quotes
    Given a Lua script that calls client.log with "hello" and then with 42
    When the request is sent
    Then Script Output shows "hello" with its quote marks
    And Script Output shows 42 without quote marks

  # Behaviour: SCRIPT-11
  Scenario: client.global.set keeps a value for later requests
    Given a first request whose script calls client.global.set with the name "token" and the value "abc"
    When a second request's script calls client.global.get with "token" and logs the result
    Then the log shows abc

  # Behaviour: SCRIPT-12
  Scenario: client.global clear, clearAll and isEmpty manage globals in JavaScript
    Given a JavaScript script in which the globals "a" and "b" have been set
    When the script calls client.global.clear with "a" and logs client.global.isEmpty()
    And the script then calls client.global.clearAll() and logs client.global.isEmpty() again
    Then the first log shows false and the second shows true

  # Behaviour: SCRIPT-13
  Scenario Outline: Clearing globals removes exactly the globals the caller names
    Given the globals "a", "b" and "c" have been set
    When the caller clears <cleared>
    Then the globals still set are <left>

    Examples:
      | cleared | left |
      | "a" | "b" and "c" |
      | "a" and "b" | "c" |
      | every global | none |

  # Behaviour: SCRIPT-14
  Scenario: client.exit ends the rest of a JavaScript script at once
    Given a JavaScript script that logs "before", calls client.exit(), and then logs "after"
    When the request is sent
    Then "before" appears in Script Output
    And "after" does not appear in Script Output

  # Behaviour: SCRIPT-15
  Scenario: client.responses by name gives the newest response saved under that name
    Given a request named "login" that was sent with status 200 and then sent again with status 201
    When a Lua script logs the response code from client.responses["login"]
    Then the log shows 201

  # Behaviour: SCRIPT-16
  Scenario: A Lua script reading a response name that was never sent gets nil
    Given no request named "missing" has been sent
    When a Lua script logs client.responses["missing"]
    Then the log shows nil
