Feature: HTTP URL encoding
  How query and path values are encoded, and which characters the encoding options keep or force.
  Each scenario sends a request and checks the query the server receives.

  # Behaviour: HTTP-98
  Scenario Outline: Query values are URL encoded unless skipencoded keeps existing escapes
    Given the option urlencode is "<option>"
    And a GET request to https://api.example.com/search?<input>
    When the request is sent
    Then the server receives the query "<query>"
    # An already encoded input stays as it is under both options, so a replayed URL is not encoded twice.
    Examples:
      | option | input | query |
      | always | q=a b | q=a%20b |
      | skipencoded | q=a b | q=a%20b |
      | always | q=a%20b | q=a%20b |
      | skipencoded | q=a%20b | q=a%20b |

  # Behaviour: HTTP-99
  Scenario Outline: urlencode_skip and urlencode_force change which characters are encoded
    Given the option <option> is set to the Lua pattern "<pattern>"
    And a GET request to https://api.example.com/search?<input>
    When the request is sent
    Then the server receives the query "<query>"
    Examples:
      | option | pattern | input | query |
      | urlencode_skip | %+ | q=a+b | q=a+b |
      | urlencode_force | %(%) | q=(b) | q=%28b%29 |
