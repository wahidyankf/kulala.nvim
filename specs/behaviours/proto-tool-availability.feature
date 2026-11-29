Feature: Helper tools needed by requests
  Describes what the user sees when a helper tool used by a request is missing or fails.
  Each scenario states the error, the log message or the health report for one helper problem.

  # Behaviour: PROTO-13
  Scenario Outline: A missing helper tool stops the request with an error
    Given the helper tool "<tool>" is not installed
    When a request that needs "<tool>" is run
    Then the request stops
    And an error is shown

    Examples:
      | tool    |
      | curl    |
      | grpcurl |

  # Behaviour: PROTO-14
  Scenario Outline: A helper command that is missing or fails logs its problem
    Given <condition>
    When a request that uses the helper is run
    Then the log shows "<message>"

    Examples:
      | condition                              | message           |
      | the helper command is not installed    | Command not found |
      | the helper command exits with status 3 | Code: 3           |

  # Behaviour: PROTO-45
  # Exemption(e2e): The health report lists grpcurl and websocat as helper tools, and the pinned toolset installs neither, so the Given that grpcurl is installed cannot hold here; alternative-proof: tests/functional/behaviours/proto-tool-availability_spec.lua
  @e2e-exempt
  Scenario: The health check lists each helper tool with its status
    Given websocat is not installed
    And curl, grpcurl and openssl are installed
    When the user runs the health check
    Then the report lists curl, grpcurl, websocat and openssl
    And the report marks websocat as missing and the other three as found
