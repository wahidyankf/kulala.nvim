Feature: Syntax diagnostics in request files
  Describes the diagnostic the editor shows for a request block that cannot be parsed.
  Each scenario states the diagnostic text for one syntax error.

  # Behaviour: PROTO-99
  Scenario: A syntax error shows a diagnostic that names the request block
    Given a request block named "login" with a line that is not valid request syntax
    When the buffer is checked for errors
    Then the editor shows the diagnostic "Parsing error [in login]"
