Feature: HTTP headers and cookies
  How header lines, cookie lines and the cookie jar shape what a request sends and keeps.
  Each scenario sends a request and checks the headers or cookies that the server or the jar sees.

  # Behaviour: HTTP-12
  Scenario: Header lines keep their names and an empty value is still sent
    Given a request with the headers "X-Client-Name: kulala" and "X-Empty:"
    When the request is sent
    Then the server receives the header "X-Client-Name" with the value "kulala"
    And the server receives the header "X-Empty" with an empty value

  # Behaviour: HTTP-13
  Scenario: Several Cookie lines are merged into one Cookie header
    Given a request with the header "Cookie: session=abc" and the header "Cookie: theme=dark"
    When the request is sent
    Then the server receives one Cookie header that holds session=abc and theme=dark

  # Behaviour: HTTP-14
  Scenario: Default headers from the env file apply unless the request sets them
    Given the active env file sets the default headers "X-Api-Version: 1" and "Accept: text/plain"
    And a request sets the header "Accept: application/json"
    When the request is sent
    Then the server receives "X-Api-Version: 1" and "Accept: application/json"

  # Behaviour: HTTP-31
  Scenario Outline: Responses that set cookies are saved unless write_cookies is off
    Given write_cookies is set to <setting>
    And the response to a request sets the cookie "sid" to "1"
    When the request is sent
    Then the cookie jar <outcome> the cookie sid with the value 1
    Examples:
      | setting | outcome |
      | true | holds |
      | false | does not hold |

  # Behaviour: HTTP-32
  Scenario: A no-cookie-jar tag keeps that request cookies out of the jar
    Given a request tagged "# @no-cookie-jar" whose response sets the cookie "tmp" to "1"
    When the request is sent
    Then the cookie jar does not hold the cookie tmp

  # Behaviour: HTTP-33
  Scenario: An attach-cookie-jar tag sends the saved jar with the request
    Given the cookie jar holds the cookie sid with the value 1
    And a request is tagged "# @attach-cookie-jar"
    When the request is sent
    Then the server receives a Cookie header that holds sid=1
