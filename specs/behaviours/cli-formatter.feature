Feature: HTTP buffer formatting rules
  Describes how the format action rewrites request lines, headers, variables, metadata and bodies in an http buffer.
  Each scenario formats a small buffer and checks the resulting text.

  # Behaviour: CLI-53
  # Exemption(e2e): The ### line is a Lua edit to buffer text and this request has no JSON body, so no jq process or other boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-formatter_spec.lua
  @e2e-exempt
  Scenario: Formatting a buffer that starts with a request adds a ### line above it
    Given an http buffer whose first line is the request "GET https://api.example.com/users"
    When the whole buffer is formatted
    Then the first line of the buffer is "###"

  # Behaviour: CLI-54
  # Exemption(e2e): Adding HTTP/1.1 and capitalising headers are Lua edits to buffer lines with no JSON body, so no process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-formatter_spec.lua
  @e2e-exempt
  Scenario: Formatting adds HTTP/1.1 to request lines and capitalises header names
    Given an http buffer with the request "GET https://api.example.com/users"
    And the same buffer has the header "content-type: application/json"
    When the whole buffer is formatted
    Then the request line reads "GET https://api.example.com/users HTTP/1.1"
    And the header line reads "Content-Type: application/json"

  # Behaviour: CLI-55
  # Exemption(e2e): Sorting variables and metadata is a Lua table operation on buffer lines with no JSON body, so no process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-formatter_spec.lua
  @e2e-exempt
  Scenario: Variables and metadata are sorted alphabetically by default
    Given an http buffer with the variables "@zeta=1" and "@alpha=2"
    And the same buffer has the metadata "# @title Users" and "# @name GetUsers"
    When the whole buffer is formatted
    Then "@alpha = 2" is listed before "@zeta = 1"
    And "# @name GetUsers" is listed before "# @title Users"

  # Behaviour: CLI-56
  # Exemption(e2e): Sorting commands under the commands sort option is a Lua operation on buffer text, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-formatter_spec.lua
  @e2e-exempt
  Scenario: Commands are sorted alphabetically when the commands sort option is on
    Given the commands sort option is on
    And an http request has the commands "run #Login" and then "run #Create"
    When the whole buffer is formatted
    Then "run #Create" is listed before "run #Login"

  # Behaviour: CLI-57
  # Exemption(e2e): Splitting five query parameters onto separate lines is string work on one request line, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-formatter_spec.lua
  @e2e-exempt
  Scenario: A query string with five parameters is split onto separate lines
    Given an http buffer with the request "GET https://api.example.com/search?a=1&b=2&c=3&d=4&e=5"
    When the whole buffer is formatted
    Then the query parameters each start on their own line
    And the first parameter starts with "?" and the others start with "&"

  # Behaviour: CLI-58
  Scenario: A JSON body is pretty-printed with its keys sorted
    Given a POST request with the JSON body {"b": 1, "a": {"d": 2, "c": 3}}
    When the whole buffer is formatted
    Then the body is printed over several lines
    And the key "a" is printed before the key "b"

  # Behaviour: CLI-59
  Scenario: Unquoted variables in a JSON body get quotes
    Given a POST request with the JSON body {"id": {{userId}}}
    When the whole buffer is formatted
    Then the body contains "id": "{{userId}}"

  # Behaviour: CLI-63
  # Exemption(e2e): A raw body is kept as written and only JSON bodies pass through the jq process, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-formatter_spec.lua
  @e2e-exempt
  Scenario: A raw body is kept exactly as written, including its spacing
    Given a POST request with the raw body "name:   Ann"
    When the whole buffer is formatted
    Then the body is still "name:   Ann"

  # Behaviour: CLI-64
  # Exemption(e2e): A shared block with no URL is kept as Lua buffer text with no JSON body, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-formatter_spec.lua
  @e2e-exempt
  Scenario: A block with no URL is formatted and keeps its variables, metadata and scripts
    Given a shared block with no URL that holds the variable "@ENV_PROJECT = project_name"
    And the same block holds the metadata "# @curl-connect-timeout 200" and an inline pre-request script
    When the whole buffer is formatted
    Then the variable, the metadata and the pre-request script are all kept in the block

  # Behaviour: CLI-65
  # Exemption(e2e): The syntax-error prompt is a Neovim question over buffer text with default No, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-formatter_spec.lua
  @e2e-exempt
  Scenario: Formatting a buffer with syntax errors asks first and the default answer is No
    Given an http buffer with a request block that has a syntax error
    When the whole buffer is formatted and the question about errors gets the default answer
    Then the buffer is left unchanged

  # Behaviour: CLI-66
  # Exemption(e2e): Range formatting rewrites header lines inside a Neovim selection, which is buffer state only, so no process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-formatter_spec.lua
  @e2e-exempt
  Scenario: Range formatting changes only the requests inside the selected range
    Given an http buffer with two requests that each have the header "content-type: text/plain"
    When only the first request is formatted with range formatting
    Then the header of the first request reads "Content-Type: text/plain"
    And the header of the second request still reads "content-type: text/plain"
