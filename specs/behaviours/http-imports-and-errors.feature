Feature: HTTP imports, runs and document errors
  How import and run lines bring in other .http files, and what is logged when a file cannot be loaded or parsed.
  Each scenario checks the requests that run, the variables that apply, or the message that is logged.

  # Behaviour: HTTP-76
  Scenario Outline: Import and run lines bring in another file
    Given the file vars.http sets the variable region to eu
    And the file other.http holds one GET request to https://api.example.com/status
    And the .http file holds the line "<line>" followed by a POST request with the body "{{region}}"
    When the file is run
    Then <outcome>
    Examples:
      | line | outcome |
      | import ./vars.http | the POST request sends the body eu |
      | run ./other.http | the GET request in other.http is sent to api.example.com |

  # Behaviour: HTTP-77
  Scenario: A run line with a hash name runs that named request
    Given the .http file holds a request named login to https://api.example.com/login and a line "run #login"
    When the file is run
    Then the login request is sent once

  # Behaviour: HTTP-78
  Scenario: A run line with variables overrides them for that run
    Given the .http file sets the variable user to ada
    And it holds a GET request named getUser to https://api.example.com/users/{{user}}
    And a line reads "run #getUser (@user=grace)"
    When the file is run
    Then the run request is sent to /users/grace

  # Behaviour: HTTP-79
  Scenario: Nested import and run chains are followed
    Given a.http runs b.http, b.http imports c.http, and c.http sets the variable token to abc
    And a request in a.http after the run line sends the body "{{token}}"
    When a.http is run
    Then the request in a.http sends the body abc

  # Behaviour: HTTP-80
  Scenario Outline: A missing import or run file or deep nesting logs a warning
    Given <case>
    When the file is run
    Then <warning>
    Examples:
      | case | warning |
      | the .http file holds the line "import ./absent.http" | a warning names the file absent.http |
      | a chain of .http files is nested more than ten levels deep | a warning reports the nesting depth limit |

  # Behaviour: HTTP-81
  Scenario: A document that cannot be parsed logs a parse error with a traceback
    Given an .http file that the parser cannot read
    When the file is run
    Then an error titled "Errors parsing the document" is logged with a traceback
