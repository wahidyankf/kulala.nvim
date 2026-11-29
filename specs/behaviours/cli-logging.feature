Feature: Message levels and error detail
  Describes how the debug setting decides which messages are shown and how much of an error is printed.
  Each scenario sets the debug setting, logs a message and checks what is shown.

  # Behaviour: CLI-93
  Scenario Outline: The debug level decides which message levels are shown
    Given the debug setting is <debug>
    When Kulala logs an info message, a warning and an error message
    Then the shown messages are <shown>
    Examples:
      | debug | shown |
      | 0 | none |
      | 3 | the info message, the warning and the error |

  # Behaviour: CLI-94
  Scenario Outline: An error shows only its first line unless the debug level is above 3
    Given the debug setting is <debug>
    When Kulala logs an error message with three lines
    Then <shown> is shown
    Examples:
      | debug | shown |
      | 3 | only the first line of the error |
      | 4 | all three lines of the error |

  # Behaviour: CLI-95
  Scenario: With debug set to true each debug message is shown with a time stamp
    Given the debug setting is true
    When Kulala logs the debug message "parser started"
    Then the message "parser started" is shown with a time stamp in front of it
