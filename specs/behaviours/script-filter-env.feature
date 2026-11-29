Feature: jq filters and values captured from responses
  Directives and filters move parts of a response into the body or into variables for later requests.
  References such as {{name.response.body}} read values from a named earlier response.

  # Behaviour: SCRIPT-84
  Scenario: The jq directive replaces the response body with the filter output
    Given the server answers with the JSON body {"items":[1,2]} and the request carries the directive "# @jq .items"
    When the response is shown
    Then the body shows the array 1 and 2

  # Behaviour: SCRIPT-85
  Scenario: Pressing F opens a JQ Filter line and Enter applies the typed filter
    Given a response with the JSON body {"name":"Ada","age":36} is shown
    When the user presses F, types .name and presses Enter
    Then the body shows the filtered value Ada

  # Behaviour: SCRIPT-86
  Scenario: A jq error logs Failed to filter with jq and keeps the body
    Given a JSON response body {"a":1} and the directive "# @jq .["
    When the response is shown
    Then a notice reads Failed to filter with jq
    And the body is shown unchanged

  # Behaviour: SCRIPT-87
  Scenario: A jq filter on a non-JSON body logs a jq error instead of skipping silently
    Given a plain text response body "hello" and the directive "# @jq .name"
    When the response is shown
    Then a jq error is logged

  # Behaviour: SCRIPT-88
  Scenario: The env-stdin-cmd directive sets a variable from the command output
    Given a response body "abc" and the directive "# @env-stdin-cmd UPPER tr a-z A-Z"
    When the next request uses {{UPPER}} in its URL
    Then {{UPPER}} is replaced by ABC

  # Behaviour: SCRIPT-89
  Scenario: A failed env-stdin-cmd still sets the variable from what its command printed
    Given a response and a directive whose command prints "partial" and then exits with an error
    When the next request uses {{PART}} in its URL
    Then {{PART}} is replaced by partial

  # Behaviour: SCRIPT-90
  Scenario: The stdin-cmd directive runs a command on the body and discards its output
    Given a response body and the directive "# @stdin-cmd" with a command that writes its input to a file
    When the response is shown
    Then the file holds the body text
    And the body is shown unchanged

  # Behaviour: SCRIPT-91
  Scenario: The env-json-key directive sets a variable from a JSON response value
    Given a response body {"data":{"token":"t1"}} and the directive "# @env-json-key TOKEN data.token"
    When the next request uses {{TOKEN}} in its URL
    Then {{TOKEN}} is replaced by t1

  # Behaviour: SCRIPT-92
  Scenario: Bad JSON for env-json-key logs JSON parsing failed
    Given a response body that is not JSON and the directive "# @env-json-key TOKEN data.token"
    When the response is processed
    Then a notice reads JSON parsing failed

  # Behaviour: SCRIPT-93
  Scenario: The env-header-key directive sets a variable from a response header
    Given a response with the header X-Session set to s9 and the directive "# @env-header-key SESSION X-Session"
    When the next request uses {{SESSION}} in its URL
    Then {{SESSION}} is replaced by s9

  # Behaviour: SCRIPT-94
  Scenario: A missing header for env-header-key logs Header not found
    Given a response without an X-Session header and the directive "# @env-header-key SESSION X-Session"
    When the response is processed
    Then a notice reads Header not found

  # Behaviour: SCRIPT-95
  Scenario: A response header reference reads a header of a named earlier response
    Given a request named "login" whose response has the header X-Id set to 5
    When a later request uses {{login.response.headers.X-Id}} in its URL
    Then the reference is replaced by 5

  # Behaviour: SCRIPT-96
  Scenario: Header names in response references ignore letter case
    Given a request named "login" whose response has the header X-Id set to 5
    When a later request uses {{login.response.headers.x-id}} in its URL
    Then the reference is replaced by 5

  # Behaviour: SCRIPT-97
  Scenario: A body reference reads a value from a named response JSON body
    Given a request named "login" whose response body is {"user":{"name":"Ada"}}
    When a later request uses {{login.response.body.$.user.name}} in its URL
    Then the reference is replaced by Ada

  # Behaviour: SCRIPT-98
  Scenario: A cookie reference reads a cookie of a named earlier response
    Given a request named "login" whose response sets the cookie session to abc
    When a later request uses {{login.response.cookies.session.value}} in its URL
    Then the reference is replaced by abc
