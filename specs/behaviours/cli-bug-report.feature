Feature: Bug report window and GitHub issue filing
  Describes the bug report window and the GitHub CLI steps that file an issue from it.
  Each scenario opens the report, presses a key or files the report, and checks the result.

  # Behaviour: CLI-96
  Scenario: An error asks to generate a bug report when generate_bug_report is on
    Given the generate_bug_report option is on
    When Kulala logs an error message
    Then the question "This looks like a bug. Would you like to generate a bug report?" is asked
    And the choices are Yes and No

  # Behaviour: CLI-97
  Scenario: The bug report window lists the title, request, error, health and config sections
    When the bug report window is opened
    Then the window lists the sections Title, Request, Error, Health and User Config

  # Behaviour: CLI-98
  # Exemption(e2e): The S row files the report through the real GitHub CLI, which needs a GitHub login and api.github.com that this offline runner lacks; alternative-proof: tests/functional/behaviours/cli-bug-report_spec.lua
  @e2e-exempt
  Scenario Outline: Keys in the bug report window close it or file the report as an issue
    Given the bug report window is open
    When the user presses <key>
    Then <result>
    Examples:
      | key | result |
      | q | the window closes |
      | the leader key then S | a GitHub issue is filed with the report |

  # Behaviour: CLI-99
  Scenario: Without the GitHub CLI installed a warning asks for it
    Given the GitHub CLI is not installed
    When the report is filed as an issue
    Then the warning "Please install GitHub CLI to create issues." is shown

  # Behaviour: CLI-100
  # Exemption(e2e): The login row needs a live 401 from api.github.com and the code-1 row needs a forced API failure, which an offline runner cannot arrange; alternative-proof: tests/functional/behaviours/cli-bug-report_spec.lua
  @e2e-exempt
  Scenario Outline: An unauthenticated GitHub CLI prints a login hint and other failures print the code
    Given the GitHub CLI fails with <failure>
    When the report is filed as an issue
    Then the output shows <message>
    Examples:
      | failure | message |
      | a missing login | a message that GitHub CLI is not authenticated, with a hint to run gh auth login |
      | an error with code 1 | "Failed to create issue, code: 1" followed by the error text |

  # Behaviour: CLI-101
  # Exemption(e2e): Printing the issue link needs the real GitHub CLI to create an issue on api.github.com with a login the offline runner does not hold; alternative-proof: tests/functional/behaviours/cli-bug-report_spec.lua
  @e2e-exempt
  Scenario: A created issue prints its success message and link
    Given the GitHub CLI creates the issue and returns its web link
    When the report is filed as an issue
    Then the message "Issue created successfully:" followed by the web link is shown

  # Behaviour: CLI-102
  Scenario: Calling the generate_bug_report function opens the report window
    When the generate_bug_report function of the kulala module is called
    Then the bug report window opens
