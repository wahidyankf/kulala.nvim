Feature: Script errors and unreadable script files
  A script error is reported and shown, and it does not fail the request by itself.
  An unreadable script file is logged, and the request still runs.

  # Behaviour: SCRIPT-53
  Scenario: A Lua load or run error is shown as an error notice
    Given a Lua pre-request script with a syntax error
    When the request is sent
    Then an error notice describes the Lua error

  # Behaviour: SCRIPT-54
  Scenario: JavaScript error output is shown as an error and in Script Output
    Given a JavaScript pre-request script that throws an error with the text "bad input"
    When the request is sent
    Then an error notice is shown
    And Script Output shows "bad input"

  # Behaviour: SCRIPT-55
  Scenario: An unreadable script file logs an error and the request still runs
    Given a request whose script file cannot be read
    When the request is sent
    Then an error is logged
    And the server receives the request

  # Behaviour: SCRIPT-60
  Scenario: A script error alone does not stop or fail a request
    Given a pre-request JavaScript script that throws an error
    When the request is sent
    Then the server receives the request
    And the request is not marked failed
