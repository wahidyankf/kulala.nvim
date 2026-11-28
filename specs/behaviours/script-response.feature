Feature: Response object in post-request scripts
  Post-request scripts read the status, body and headers of the response they received.
  Header lookups match the name exactly, and a header that is missing gives null.

  # Behaviour: SCRIPT-32
  Scenario: response.responseCode and response.status both give the HTTP status code
    Given the server answers the request with status 201
    When a post-request script logs response.responseCode and response.status
    Then the log shows 201 twice

  # Behaviour: SCRIPT-33
  Scenario Outline: response.body is a parsed object for JSON and the raw text otherwise
    Given the server answers with the body <body>
    When a post-request script logs <expression>
    Then the log shows <shown>

    Examples:
      | body | expression | shown |
      | {"name":"Ada"} | response.body.name | Ada |
      | hello | response.body | hello |

  # Behaviour: SCRIPT-34
  Scenario: response.headers.valueOf returns the first value or null
    Given the server answers with the header "X-Rate: 5"
    When a post-request script logs response.headers.valueOf for "X-Rate" and then for "X-Missing"
    Then the log shows 5 and then null

  # Behaviour: SCRIPT-35
  Scenario: response.headers.valuesOf returns every value of a repeated header
    Given the server answers with two Set-Cookie headers, "a=1" and "b=2"
    When a post-request script logs response.headers.valuesOf for "Set-Cookie"
    Then the log lists both "a=1" and "b=2"

  # Behaviour: SCRIPT-36
  Scenario: Header lookups in scripts are case-sensitive
    Given the server answers with the header "Content-Type: application/json"
    When a post-request script logs the value looked up for "content-type" and then for "Content-Type"
    Then the first lookup shows null
    And the second lookup shows application/json

  # Behaviour: SCRIPT-37
  Scenario: A pre-request JavaScript script has no response or assert objects
    Given a pre-request JavaScript script
    When the script logs the type of response and the type of assert
    Then the log shows undefined for both
