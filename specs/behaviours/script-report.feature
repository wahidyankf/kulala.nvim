Feature: Script output and summary in the run report
  The report shows script output under direction markers, and a summary of requests and asserts.
  Display settings under the ui.report options decide what is shown.

  # Behaviour: SCRIPT-56
  Scenario: Pre- and post-request script output sit under --> and <-- markers
    Given a pre-request script that prints "before" and a post-request script that prints "after"
    When the run report is shown
    Then "before" sits under a --> marker
    And "after" sits under a <-- marker

  # Behaviour: SCRIPT-57
  Scenario Outline: ui.report.show_script_output decides when script output is shown
    Given the setting ui.report.show_script_output is <setting>
    And a request with a script that prints "hello" whose request <outcome>
    When the run report is shown
    Then the script output <shown>

    Examples:
      | setting | outcome | shown |
      | true | succeeds | is shown |
      | false | succeeds | is not shown |
      | on_error | succeeds | is not shown |
      | on_error | fails | is shown |

  # Behaviour: SCRIPT-58
  Scenario: ui.disable_script_print_output hides the notices printed by scripts
    Given the setting ui.disable_script_print_output is true
    When a JavaScript script calls client.log with "hi" and the request is sent
    Then no notice shows the text "hi"

  # Behaviour: SCRIPT-59
  Scenario: Several JavaScript scripts in one phase show the output of each one, in order
    Given a request with two JavaScript pre-request scripts, the first printing "one" and the second printing "two"
    When the request is sent
    Then the script output shows "one" before "two"
    And the script output shows "one" and "two"

  # Behaviour: SCRIPT-61
  Scenario: The report lists the responses of the latest run only
    Given an earlier run that sent three requests
    When a later run sends one request and the run report is shown
    Then the report lists one response

  # Behaviour: SCRIPT-62
  Scenario: The report summary counts requests and asserts, in total and failed
    Given a run of three requests, one of which fails, with four asserts, one of which fails
    When the run report is shown
    Then the summary counts 3 requests in total and 1 failed
    And the summary counts 4 asserts in total and 1 failed

  # Behaviour: SCRIPT-63
  Scenario: ui.report.show_summary set to false hides the Summary table
    Given the setting ui.report.show_summary is false
    When the run report is shown
    Then the report has no Summary table

  # Behaviour: SCRIPT-64
  Scenario Outline: The summary line shows Env, Status and Assert as success, failed or a dash
    Given the active environment is "dev"
    And a request that <response> and <asserts>
    When the run report is shown
    Then the summary line shows Env dev, Status <status> and Assert <assert>

    Examples:
      | response | asserts | status | assert |
      | returns 200 | has no asserts | 200 | - |
      | returns 500 | has no asserts | 500 | - |
      | returns 200 | has one passing assert | 200 | success |
      | returns 200 | has one failing assert | 200 | failed |

  # Behaviour: SCRIPT-65
  Scenario: A top-level show_request_summary setting hides the request summary
    Given the top-level setting show_request_summary is false
    And the ui.show_request_summary setting is left at its default
    When the run report is shown
    Then the request summary is hidden

  # Behaviour: SCRIPT-66
  Scenario Outline: ui.report.show_asserts_output decides when assert output is shown
    Given the setting ui.report.show_asserts_output is <setting>
    And a request with an assert that <result>
    When the run report is shown
    Then the assert output <shown>

    Examples:
      | setting | result | shown |
      | true | passes | is shown |
      | false | fails | is not shown |
      | on_error | passes | is not shown |
      | on_error | fails | is shown |
      | failed_only | passes | is not shown |
      | failed_only | fails | is shown |

  # Behaviour: SCRIPT-67
  Scenario: show_asserts_output on_error follows the request status, not the assert status
    Given the setting ui.report.show_asserts_output is on_error
    And a request that returns status 500 whose asserts all pass
    When the run report is shown
    Then the assert output is shown
