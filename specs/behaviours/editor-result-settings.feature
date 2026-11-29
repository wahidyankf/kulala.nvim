Feature: Result window display options
  Covers the options that change where the result window opens, what it shows first and how it is labelled.
  Each scenario sets one option or one default and checks the result window it changes.

  # Behaviour: EDITOR-57
  Scenario: Winbar shows each pane tab with its key and the navigation hints
    Given the winbar is shown in the result window
    When the user looks at the winbar
    Then each pane tab shows its key
    And the winbar shows the < and > navigation hints

  # Behaviour: EDITOR-58
  Scenario: With the winbar off the result window shows a help hint
    Given the winbar is turned off in the ui options
    When the result window opens
    Then the result window shows the hint "? - help"

  # Behaviour: EDITOR-59
  Scenario: Summary line shows the request name, status, duration, URL and environment
    Given the environment dev is selected
    And a request named login sends GET /login to a local test server that answers 200
    When the request runs
    Then the summary line shows login, status 200, the duration, the URL and dev

  # Behaviour: EDITOR-60
  Scenario: default_view picks the pane shown after each request
    Given default_view is set to headers
    When the user runs a request
    Then the result window shows the headers pane

  # Behaviour: EDITOR-61
  Scenario: A default_view function draws the pane from the response
    Given default_view is a function that opens a window and shows the line "status is 200" in it
    When the user runs a request that answers 200
    Then the window the function opened shows the line "status is 200"

  # Behaviour: EDITOR-65
  Scenario: Report pane lists line, URL, status, time and duration for each request
    Given a file with two requests has been run
    When the user shows the report pane
    Then each request entry shows its line number, URL, status, time and duration

  # Behaviour: EDITOR-66
  Scenario: Report summary totals the requests and asserts when show_summary is on
    Given show_summary is on for the report
    And a run of two requests included one assert
    When the user shows the report pane
    Then the summary shows 2 requests and 1 assert

  # Behaviour: EDITOR-67
  Scenario Outline: Report options show or hide script and assert output
    Given the report option <option> is set to <value>
    And a run of a request included a script print and an assert
    When the user shows the report pane
    Then the report <shown> the <kind> output

    Examples:
      | option | value | kind | shown |
      | show_script_output | true | script | shows |
      | show_script_output | false | script | hides |
      | show_asserts_output | true | assert | shows |
      | show_asserts_output | false | assert | hides |

  # Behaviour: EDITOR-69
  Scenario: Responses above max_response_size are not shown
    Given the max_response_size option is 100 bytes
    And the response body is 1000 bytes
    When the user runs the request
    Then the response body is not shown in the result window

  # Behaviour: EDITOR-71
  Scenario Outline: display_mode decides whether results open as a split or a float
    Given display_mode is <mode>
    When the user runs a request
    Then the result window opens as a <shape>

    Examples:
      | mode | shape |
      | split | split |
      | float | float |

  # Behaviour: EDITOR-72
  Scenario Outline: Split and window options place and style the result window
    Given the <setting> setting is <value>
    And display_mode is split
    When the user runs a request
    Then <outcome>

    Examples:
      | setting | value | outcome |
      | split_direction | horizontal | the result window opens as a horizontal split instead of a vertical one |
      | win_opts window wrap | false | the result window has wrap turned off |

  # Behaviour: EDITOR-73
  Scenario: default_winbar_panes picks and orders the winbar tabs
    Given default_winbar_panes lists the headers pane before the body pane
    When the result window opens
    Then the winbar shows a headers tab followed by a body tab

  # Behaviour: EDITOR-74
  Scenario: winbar_labels sets the text of a winbar tab
    Given winbar_labels sets the label of the body tab to Response
    When the result window opens
    Then the body tab in the winbar reads Response

  # Behaviour: EDITOR-75
  # Exemption(e2e): The hover float that shows a variable value is drawn by Neovim from buffer variables, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-result-settings_spec.lua
  @e2e-exempt
  Scenario: Float shows a variable value after the cursor rests on it
    Given show_variable_info_text is set to float
    When the cursor rests for a moment on the variable {{host}}
    Then a floating window shows the variable name host and its value

  # Behaviour: EDITOR-76
  Scenario Outline: show_icons marks each request while it runs and after it ends
    Given show_icons is on
    And a request is <state>
    Then a <mark> mark shows beside the request line

    Examples:
      | state | mark |
      | running | loading |
      | finished with status 200 | done |
      | failed with a connection error | error |

  # Behaviour: EDITOR-77
  # Exemption(e2e): The syntax_hl option maps a highlight group for variables inside Neovim only, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-result-settings_spec.lua
  @e2e-exempt
  Scenario: syntax_hl sets the highlight group used for variables in http files
    Given syntax_hl maps the variable group of http files to String
    When an http buffer that uses the variable {{host}} is shown
    Then the variable is highlighted with the String group

  # Behaviour: EDITOR-78
  Scenario: disable_script_print_output hides print output from scripts
    Given disable_script_print_output is on
    And a pre-request script prints hello
    When the user shows the script output pane
    Then the pane still shows hello, but the script did not print hello as it ran

  # Behaviour: EDITOR-80
  Scenario: disable_news_popup hides the update and Christmas footers
    Given disable_news_popup is on
    And kulala was upgraded since the last start
    When the result window opens
    Then the result window shows no update or Christmas footer

  # Behaviour: EDITOR-81
  Scenario: After an upgrade the footer points to g? for the changelog
    Given kulala was upgraded since the last start
    When the result window opens
    Then the footer tells the user to press g? to read the changelog

  # Behaviour: EDITOR-82
  # Exemption(integration): the footer reads the machine clock, so integration cannot fix the December 15 and January 15 edges; alternative-proof: tests/unit/behaviours/editor-result-settings_spec.lua
  @integration-exempt
  # Exemption(e2e): The Christmas footer reads the machine date through os.date, which a test cannot set to a chosen day without a clock mock, and the pinned runner provides no such mock; alternative-proof: tests/unit/behaviours/editor-result-settings_spec.lua
  @e2e-exempt
  Scenario Outline: Christmas footer shows from December 15 to January 15 unless grinch mode is on
    Given grinch_mode is <grinch_mode>
    And today is <date>
    When the result window opens
    Then the Christmas footer is <shown>

    Examples:
      | grinch_mode | date | shown |
      | off | December 14 | not shown |
      | off | December 15 | shown |
      | off | January 15 | shown |
      | off | January 16 | not shown |
      | on | December 25 | not shown |

  # Behaviour: EDITOR-126
  Scenario: Verbose view highlights connection, TLS, header and JSON key lines
    Given a verbose result shows connection, TLS, header and JSON lines
    When the verbose result is displayed
    Then connection lines use the Comment highlight
    And TLS handshake lines use the Identifier highlight
    And header lines use the Statement highlight
    And JSON key lines use a highlight of their own

  # Behaviour: EDITOR-127
  # Exemption(e2e): The ERROR label and key colours are Neovim syntax groups on error text the integration binding already builds, so no grpcurl process is reached; alternative-proof: tests/functional/behaviours/editor-result-settings_spec.lua
  @e2e-exempt
  Scenario: gRPC error view highlights the ERROR label and the Code, Message and Details keys
    Given a gRPC error shows the lines ERROR, Code, Message and Details
    When the gRPC error view is displayed
    Then the ERROR label uses the Error highlight
    And the Code, Message and Details keys use the WarningMsg highlight
