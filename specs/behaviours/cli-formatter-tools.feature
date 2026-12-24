Feature: External formatter tools for bodies, scripts and formatter updates
  Describes which external tool formats each body or script, and what the user sees when a tool is missing or fails.
  Each scenario checks the formatted text or the message for one tool case.

  # Behaviour: CLI-60
  Scenario: An XML body is pretty-printed with xmllint when xmllint is installed
    Given xmllint is installed and a POST request has the XML body "<a><b>1</b></a>"
    When the whole buffer is formatted
    Then the body is printed with the element b on its own line

  # Behaviour: CLI-61
  Scenario: A GraphQL body is pretty-printed with oxfmt when oxfmt is installed
    Given oxfmt is installed and a GraphQL request has the query "query { users { id name } }" split over three lines
    When the whole buffer is formatted
    Then the body is printed over several lines

  # Behaviour: CLI-62
  Scenario: Each script block is formatted by the tool for its language
    Given a Lua script block marked with "-- lua" and a JavaScript script block, both unformatted
    And stylua and oxfmt are installed
    When the whole buffer is formatted
    Then the Lua block is formatted by stylua
    And the JavaScript block is formatted by oxfmt

  # Behaviour: CLI-67
  Scenario: Invalid JSON prints a formatter error with the 1-based line and keeps the body
    Given an http buffer whose POST request has the JSON body "{ bad json" starting on buffer line 5
    When the whole buffer is formatted
    Then the output shows "Formatter error for json at line 5"
    And the body is kept as it was written

  # Behaviour: CLI-68
  Scenario: A missing jq prints a failed-to-start message for json
    Given jq is not installed and a POST request has the JSON body "{}"
    When the whole buffer is formatted
    Then the output shows "Failed to start formatter for json"

  # Behaviour: CLI-69
  Scenario: A missing formatter tool leaves the text unchanged and shows a warning
    Given xmllint is not installed and a POST request has the XML body "<a/>"
    When the whole buffer is formatted
    Then the body stays "<a/>"
    And a warning reads "Formatting failed: xmllint is not available."

  # Behaviour: CLI-70
  # Exemption(e2e): The first use installs kulala-fmt from the public pnpm registry, a network boundary the offline pinned runner does not provide; alternative-proof: tests/functional/behaviours/cli-formatter-tools_spec.lua
  @e2e-exempt
  Scenario: The first use of the formatter installs kulala-fmt with pnpm and says it is updating
    Given the installed formatter version differs from the version the plugin ships
    When a conversion or a format needs the formatter
    Then the message "Updating formatter...please wait" is shown
    And kulala-fmt is installed with pnpm

  # Behaviour: CLI-71
  # Exemption(e2e): The failing install or build step is a real pnpm run against the public npm registry, which the offline pinned runner does not provide; alternative-proof: tests/functional/behaviours/cli-formatter-tools_spec.lua
  @e2e-exempt
  Scenario Outline: A pnpm install or build failure prints a formatter error
    Given the pnpm <step> step of the formatter fails with an error
    When the formatter is updated
    Then the output shows "<message>" followed by the pnpm command
    Examples:
      | step | message |
      | install | Formatter install failed: |
      | build | Formatter build failed: |
