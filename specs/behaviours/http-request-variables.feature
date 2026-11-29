Feature: HTTP request variables
  How {{NAME.response...}} and {{NAME.request...}} references read values from a named request.
  Each scenario runs a named request first, then checks the value a later request sends.

  # Behaviour: HTTP-51
  Scenario: A named response body path reads a value from an earlier response
    Given a request named login returns the body {"token": "abc"}
    And a later POST request with the body {"auth": "{{login.response.body.$.token}}"}
    When the two requests are run in order
    Then the later request sends the body {"auth": "abc"}

  # Behaviour: HTTP-52
  Scenario: A named request header reference reads a header that the request sent
    Given a request named login sends the header "X-Trace: t-9"
    And a later POST request with the header "Content-Type: text/plain" and the body "{{login.request.headers.X-Trace}}"
    When the two requests are run in order
    Then the later request sends the body t-9

  # Behaviour: HTTP-53
  Scenario: Response header lookup ignores name case and uses the first value
    Given a request named login returns the headers "X-Rate: 5" and "X-Rate: 6"
    And a later POST request with the header "Content-Type: text/plain" and the body "{{login.response.headers.x-rate}}"
    When the two requests are run in order
    Then the later request sends the body 5

  # Behaviour: HTTP-54
  Scenario: A cookie value is read from a named response
    Given a request named login sets the cookie sid to abc
    And a later POST request with the header "Content-Type: text/plain" and the body "{{login.response.cookies.sid.value}}"
    When the two requests are run in order
    Then the later request sends the body abc

  # Behaviour: HTTP-55
  Scenario: A reference to a request that has not been run is sent as text
    Given a POST request with the header "Content-Type: text/plain" and the body "{{later.response.body.$.id}}"
    And no request named later has been run
    When the request is sent
    Then the server receives the body {{later.response.body.$.id}} as plain text

  # Behaviour: HTTP-56
  Scenario: A whole response body reference gives the full body text
    Given a request named login returns the body {"token": "abc"}
    And a later POST request with the header "Content-Type: text/plain" and the body "{{login.response.body.*}}"
    When the two requests are run in order
    Then the later request sends the body {"token": "abc"}
