Feature: HTTP dynamic variables
  How magic {{$name}} variables produce values such as UUIDs, timestamps and OAuth tokens.
  Each scenario sends a request whose body holds a dynamic variable and checks the value received.

  # Behaviour: HTTP-42
  Scenario: The uuid variable gives a new UUID-style value on each use
    Given a POST request with the body {"id": "{{$uuid}}"}
    When the request is sent twice
    Then the two ids the server receives are different
    And each id has the 8-4-4-4-12 hexadecimal form

  # Behaviour: HTTP-43
  Scenario: The timestamp variable gives the current Unix time in seconds
    Given a POST request with the header "Content-Type: text/plain" and the body "{{$timestamp}}"
    When the request is sent
    Then the server receives a whole number of seconds that matches the current Unix time to within a few seconds

  # Behaviour: HTTP-44
  Scenario: The date variable gives the local date as yyyy-mm-dd
    Given a POST request with the header "Content-Type: text/plain" and the body "{{$date}}"
    When the request is sent
    Then the server receives the local date in yyyy-mm-dd form, such as 2026-11-28

  # Behaviour: HTTP-45
  Scenario: The randomInt variable gives a whole number from 0 to 9999999
    Given a POST request with the header "Content-Type: text/plain" and the body "{{$randomInt}}"
    When the request is sent
    Then the server receives a whole number from 0 to 9999999 inclusive

  # Behaviour: HTTP-46
  Scenario: The isoTimestamp variable gives the UTC time in ISO 8601 form
    Given a POST request with the header "Content-Type: text/plain" and the body "{{$isoTimestamp}}"
    When the request is sent
    Then the server receives the current UTC time in ISO 8601 form

  # Behaviour: HTTP-47
  Scenario: The auth token variable inserts the OAuth access token of a named config
    Given an OAuth2 configuration named github holds the access token tok-123
    And a POST request with the header "Content-Type: text/plain" and the body "{{$auth.token('github')}}"
    When the request is sent
    Then the server receives the body tok-123

  # Behaviour: HTTP-48
  Scenario: The auth idToken variable inserts the OAuth id token of a named config
    Given an OAuth2 configuration named github holds the id token id-456
    And a POST request with the header "Content-Type: text/plain" and the body "{{$auth.idToken('github')}}"
    When the request is sent
    Then the server receives the body id-456

  # Behaviour: HTTP-49
  Scenario: A custom dynamic variable function fills its matching name
    Given the option custom_dynamic_variables defines a function named greeting that returns hello
    And a POST request with the header "Content-Type: text/plain" and the body "{{$greeting}}"
    When the request is sent
    Then the server receives the body hello

  # Behaviour: HTTP-50
  Scenario Outline: An unknown dynamic variable warns and a plain custom value logs an error
    Given <case>
    When the request is sent
    Then <notice>
    Examples:
      | case | notice |
      | a POST request whose body is "{{$noSuchName}}" | a warning names the unknown variable |
      | a POST request whose body is "{{$badValue}}" with a custom badValue of "text" | an error is logged |
