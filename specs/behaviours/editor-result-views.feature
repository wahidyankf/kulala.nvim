Feature: Result window panes, navigation and help
  Covers the panes of the result window, the keys that switch and move between them, and the help shown there.
  Each scenario names one key or pane and what the user sees afterwards.

  # Behaviour: EDITOR-06
  Scenario: The o key opens the result window on its default view
    Given the result window is closed and the last request has a response
    When the user presses o in an http buffer
    Then the result window opens on the pane named by default_view

  # Behaviour: EDITOR-07
  # Exemption(e2e): The i key draws the parsed request in a floating window and sends nothing, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-result-views_spec.lua
  @e2e-exempt
  Scenario: The i key shows the parsed request in a floating window
    Given the cursor is on a POST request to /items with the header Accept set to application/json
    When the user presses i on the request
    Then a floating window shows the method POST, the URL and the Accept header

  # Behaviour: EDITOR-08
  Scenario: The S key shows the timing waterfall of the last response
    Given the last response has timing data for its connection and transfer
    When the user presses S in the result window
    Then the timing waterfall of that response is shown

  # Behaviour: EDITOR-13
  # Exemption(e2e): Closing the result window with q is a Neovim window action that keeps the http buffer, so no process, file or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-result-views_spec.lua
  @e2e-exempt
  Scenario: Closing the result window with q also closes the request buffer
    Given the result window is open over an http buffer
    When the user presses q in the result window
    Then the result window closes
    And the http buffer stays open

  # Behaviour: EDITOR-14
  Scenario: The t key switches the last response between body and headers
    Given the result window shows the body of the last response
    When the user presses t in the http buffer
    Then the result window shows the headers of that response

  # Behaviour: EDITOR-45
  Scenario Outline: Pane keys switch the result window to the matching pane
    Given the result window shows a response with headers, a body and verbose output
    When the user presses <key> in the result window
    Then the result window shows the <pane> pane

    Examples:
      | key | pane |
      | H | headers |
      | B | body |
      | A | headers and body |
      | V | verbose output |
      | O | script output |
      | S | stats |
      | R | report |

  # Behaviour: EDITOR-46
  Scenario Outline: Bracket keys move to the previous or next stored response
    Given the response history holds the responses one, two and three
    And the response <start> is shown
    When the user presses <key> in the result window
    Then the response <shown> is shown

    Examples:
      | key | start | shown |
      | [ | two | one |
      | ] | two | three |

  # Behaviour: EDITOR-48
  Scenario: Enter on a result line jumps to its request in the buffer
    Given the report pane lists the request named login that starts on line 12 of the http buffer
    When the user presses Enter on the login line in the report pane
    Then the result window shows the body of the login response

  # Behaviour: EDITOR-51
  # Exemption(e2e): The ? key opens a help window that lists the result window keymaps inside Neovim, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-result-views_spec.lua
  @e2e-exempt
  Scenario: The ? key opens help that lists the result window keys
    Given the result window is open
    When the user presses ? in the result window
    Then a help window lists the result window keys such as H and q

  # Behaviour: EDITOR-52
  Scenario: The g? key shows the Kulala changelog in the result window
    Given the result window is open
    When the user presses g? in the result window
    Then the result window shows the changelog from NEWS.md

  # Behaviour: EDITOR-53
  # Exemption(e2e): The bar key only switches the result window between split and float layouts, a Neovim window action, so no process, file or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-result-views_spec.lua
  @e2e-exempt
  Scenario: The bar key switches the result window between split and float
    Given the result window is shown as a split
    When the user presses the bar key in the result window
    Then the result window is shown as a float

  # Behaviour: EDITOR-54
  # Exemption(e2e): The q key closes a floating result window, a Neovim window action with no request sent, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-result-views_spec.lua
  @e2e-exempt
  Scenario: The q key closes a floating result window
    Given the result window is shown as a float
    When the user presses q in the result window
    Then the floating result window closes

  # Behaviour: EDITOR-55
  Scenario: Enter on the JQ Filter line filters the body with that expression
    Given the body pane shows a JSON array of two items with ids 1 and 2
    When the user presses F and enters the filter .[0] on the JQ Filter line
    And the user presses Enter on that line
    Then the body pane shows only the first item with id 1

  # Behaviour: EDITOR-62
  Scenario: The All pane shows headers above the formatted body
    Given a response has a Content-Type header and the JSON body {"a":1}
    When the user shows the All pane
    Then the headers appear above the formatted body

  # Behaviour: EDITOR-63
  Scenario: Verbose pane shows connection error lines above the verbose output
    Given a request to a closed local port fails with a connection error
    When the user shows the verbose pane
    Then the error lines appear above the verbose output lines

  # Behaviour: EDITOR-64
  Scenario: Script output pane shows the pre-request and post-request output
    Given a pre-request script prints before and a post-request script prints after
    When the user shows the script output pane
    Then the pane shows the text before and the text after

  # Behaviour: EDITOR-68
  Scenario: A failed request shows its error in the result window
    Given a request to a closed local port
    When the user runs the request
    Then the result window says there is no response body and to check the verbose output
    And the verbose output shows the connection error

  # Behaviour: EDITOR-84
  Scenario: A response that cannot be displayed shows an error and offers a bug report
    Given a response whose content cannot be shown in the result window
    When the result window tries to show the response
    Then the error "Errors displaying response" appears
    And a bug report is offered
