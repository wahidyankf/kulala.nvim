Feature: Kulala CLI exit status and messages
  Describes the exit status and the messages the kulala_cli command prints for each outcome.
  Each scenario sets up one outcome and checks the printed message and the exit status.

  # Behaviour: CLI-15
  Scenario: The run exits with status 0 when every request succeeds
    Given "cli.http" holds two requests and both succeed
    When kulala_cli runs "cli.http"
    Then the output ends with the status line "Status: OK"
    And the exit status is 0

  # Behaviour: CLI-16
  Scenario: The run exits with status 1 when any request fails
    Given "cli.http" holds two requests and the second request fails
    When kulala_cli runs "cli.http"
    Then the output ends with the status line "Status: FAIL"
    And the exit status is 1

  # Behaviour: CLI-20
  Scenario: A file that does not exist is named in a message and the run exits with status 1
    When kulala_cli runs "missing.http"
    Then the output shows "File not found:" followed by the full path of "missing.http"
    And the exit status is 1

  # Behaviour: CLI-21
  Scenario: A file with no requests is named in a message and the run exits with status 1
    Given "empty.http" holds only comment lines
    When kulala_cli runs "empty.http"
    Then the output shows "No requests found in" followed by the path of "empty.http"
    And the exit status is 1

  # Behaviour: CLI-22
  Scenario: A folder with no http files is named in a message and the run exits with status 0
    Given the folder "empty" holds no .http files
    When kulala_cli runs the folder "empty"
    Then the output shows "No HTTP files found in" followed by the path of "empty"
    And the exit status is 0

  # Behaviour: CLI-23
  Scenario: The export command with no file prints a message and exits with status 1
    When kulala_cli runs the export command with no file
    Then the output shows "No input file specified"
    And the exit status is 1

  # Behaviour: CLI-24
  Scenario: A run outside any Kulala.nvim checkout asks for the plugin and exits with status 1
    Given the kulala_cli script sits in a folder with no Kulala.nvim checkout above it
    When kulala_cli runs
    Then the output shows "Kulala is not found. Please install Kulala.nvim"
    And the exit status is 1

  # Behaviour: CLI-39
  Scenario Outline: An import or export that reports a failure still exits with status 0
    When kulala_cli runs the <command> command on "missing.http"
    Then the output reports a failure
    And the exit status is 0
    Examples:
      | command |
      | export |
      | import |
