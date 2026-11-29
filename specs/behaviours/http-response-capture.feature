Feature: HTTP response capture into environment variables
  How response tags store a JSON field or a header in an environment variable.
  Each scenario sends a request with a capture tag and checks the variable that is set, or the error logged.

  # Behaviour: HTTP-63
  Scenario: An env-json-key tag stores a JSON response value in a named variable
    Given a request tagged "# @env-json-key" that stores the JSON field token of the response in the variable token
    When the request is sent
    Then the environment variable token holds the value of the token field

  # Behaviour: HTTP-64
  Scenario Outline: An env-header-key tag stores a header value and a failed lookup logs an error
    Given a request tagged "# @env-header-key" that stores the header X-Session in the variable session
    And <case>
    When the request is sent
    Then <outcome>
    Examples:
      | case | outcome |
      | the response has the header X-Session with the value s-1 | the environment variable session holds s-1 |
      | the response has no X-Session header | an error is logged |
