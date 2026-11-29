Feature: Bug report and GitHub issue
  Covers building a bug report and posting it as a GitHub issue through the GitHub CLI.
  Each scenario names one step of the posting and the message the user sees.

  # Behaviour: EDITOR-25
  Scenario: The bug report command builds a report and offers a GitHub issue
    Given a request has failed in this Neovim session
    When the user runs the bug report command
    Then a report window opens with the report text
    And the user is offered to post the report as a GitHub issue

  # Behaviour: EDITOR-26
  Scenario: Posting without the GitHub CLI warns the user to install it
    Given the gh command is not on the path
    When the user posts the bug report
    Then a warning asks the user to install the GitHub CLI

  # Behaviour: EDITOR-27
  # Exemption(e2e): Posting runs the real GitHub CLI, which learns it is not logged in only by calling api.github.com, and the end-to-end level runs with no internet connection; alternative-proof: tests/functional/behaviours/editor-bug-report_spec.lua
  @e2e-exempt
  Scenario: Posting while gh is not logged in asks the user to run gh auth login
    Given the gh command is installed but not logged in
    When the user posts the bug report
    Then the message asks the user to run gh auth login

  # Behaviour: EDITOR-28
  # Exemption(e2e): A created issue needs the real GitHub CLI to create it on api.github.com with a login, and the end-to-end level holds neither a login nor internet; alternative-proof: tests/functional/behaviours/editor-bug-report_spec.lua
  @e2e-exempt
  Scenario: A created issue shows a success message with its link
    Given the gh command is installed and logged in
    When the user posts the bug report
    Then the info message "Issue created successfully" appears with the link to the issue

  # Behaviour: EDITOR-29
  # Exemption(e2e): The S key posts through the real GitHub CLI to api.github.com, which needs a GitHub login the end-to-end level does not hold and no internet connection to reach; alternative-proof: tests/functional/behaviours/editor-bug-report_spec.lua
  @e2e-exempt
  Scenario: Leader then S in the report window posts the report as a GitHub issue
    Given the report window is open
    When the user presses the leader key then S in the report window
    Then the report is posted as a GitHub issue

  # Behaviour: EDITOR-111
  Scenario: generate_bug_report offers a bug report after each failed request
    Given generate_bug_report is on
    When a request fails with a connection error
    Then the user is offered a bug report
