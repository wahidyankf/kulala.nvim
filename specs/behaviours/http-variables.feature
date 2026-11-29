Feature: HTTP variables
  How @name=value variables and {{name}} references are set, expanded and scoped.
  Each scenario sends a request whose body or URL holds a variable reference and checks the expanded text.

  # Behaviour: HTTP-34
  Scenario Outline: An @name=value line sets a variable usable in later references
    Given a .http file holds the line "@<name>=sample" and a POST request with the body "{{<name>}}"
    When the request is sent
    Then the server receives the body sample
    Examples:
      | name |
      | base_url |
      | api-key |
      | retry2 |

  # Behaviour: HTTP-35
  Scenario: A variable value may refer to another variable and expands fully
    Given a .http file holds the lines "@first={{second}}" and "@second=done"
    And a POST request with the body "{{first}}"
    When the request is sent
    Then the server receives the body done

  # Behaviour: HTTP-36
  Scenario: A nested environment value is read with dotted names
    Given the active environment dev holds the value a as {"b": {"c": "deep"}}
    And a POST request with the body "{{a.b.c}}"
    When the request is sent
    Then the server receives the body deep

  # Behaviour: HTTP-37
  Scenario: An unknown variable is sent unchanged and an info note is logged
    Given a POST request with the body "{{missingName}}"
    When the request is sent
    Then the server receives the body {{missingName}}
    And an info note is logged

  # Behaviour: HTTP-38
  Scenario: An environment value wins over a file variable of the same name
    Given the active environment dev holds host as "https://prod.example.com"
    And the .http file sets the variable host to "https://local.example.com"
    And a GET request to {{host}}/status
    When the request is sent
    Then the server receives a GET request for /status on prod.example.com

  # Behaviour: HTTP-75
  Scenario: A variables_scope of request keeps variables to their own request
    Given variables_scope is set to "request"
    And request A sets the variable token to abc
    And request B follows request A with the body "{{token}}"
    When the two requests are sent in order
    Then request B sends the body {{token}} unchanged
