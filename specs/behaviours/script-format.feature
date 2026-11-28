Feature: Response body formatting by content type
  The body is formatted by the tool set for its Content-Type, using the contenttypes settings.
  Each contenttypes key is matched against the Content-Type value of the response.

  # Behaviour: SCRIPT-77
  Scenario: A JSON response body is shown formatted by its Content-Type tool set
    Given the server answers with Content-Type application/json and the compact body {"a":1}
    When the response is shown
    Then the body appears pretty-printed over several lines

  # Behaviour: SCRIPT-78
  Scenario: A contenttypes key is matched against the response Content-Type value
    Given a contenttypes entry for the key application/xml whose settings format XML
    And the server answers with Content-Type "application/xml; charset=utf-8" and an XML body
    When the response is shown
    Then the body is formatted with that entry's settings

  # Behaviour: SCRIPT-79
  Scenario: A string entry such as json reuses the settings of another type
    Given a contenttypes entry whose key is application/x-sample and whose value is the string json
    And the server answers with Content-Type application/x-sample and a compact JSON body
    When the response is shown
    Then the body is formatted as JSON

  # Behaviour: SCRIPT-80
  Scenario: A contenttypes key is read as a regular expression
    Given a contenttypes entry whose key is application/(json|xml) and whose settings format JSON
    And the server answers with Content-Type application/xml and a compact JSON body
    When the response is shown
    Then the body is formatted as JSON

  # Behaviour: SCRIPT-81
  Scenario: The graphql-response+json alias formats a response with that Content-Type
    Given the server answers with Content-Type application/graphql-response+json and the compact body {"data":{"a":1}}
    When the response is shown
    Then the body appears pretty-printed over several lines

  # Behaviour: SCRIPT-82
  Scenario: When several contenttypes keys match, one of their settings formats the body
    Given two contenttypes entries, "json" and "application/json", that both match the Content-Type application/json
    When the response is shown
    Then the body is formatted by one of the two matching entries

  # Behaviour: SCRIPT-83
  Scenario: A missing formatter tool shows the body unchanged with no notice
    Given the formatter tool for application/json is not installed
    And the server answers with the compact body {"a":1}
    When the response is shown
    Then the body is shown exactly as received
    And no notice is shown
