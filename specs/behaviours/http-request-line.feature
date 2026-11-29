Feature: HTTP request line
  A request line sets the method, URL and HTTP version that a request sends.
  Each scenario sends or inspects a request written in a .http file.

  # Behaviour: HTTP-01
  Scenario Outline: Method and URL on the request line are sent as written
    Given a .http file holds the request line "<line>"
    When the request is sent
    Then the server receives "<received>"
    Examples:
      | line | received |
      | PUT https://api.example.com/users/7 | a PUT request for /users/7 on api.example.com |
      | https://api.example.com/users/7 | a GET request for /users/7 on api.example.com |

  # Behaviour: HTTP-02
  Scenario Outline: The HTTP version on the request line sets the protocol used
    Given a .http file holds the request line "GET https://api.example.com/status HTTP/<version>"
    When the request is sent
    Then the request is sent over <protocol>
    Examples:
      | version | protocol |
      | 1.1 | HTTP/1.1 |
      | 2 | HTTP/2 |

  # Exemption(e2e): The pinned curl 8.18 build has no HTTP/3 support (curl --version lists no HTTP3 feature), so no real request can use it; alternative-proof: tests/functional/behaviours/http-request-line_spec.lua
  @e2e-exempt
  Scenario: The HTTP/3 version on the request line sets the protocol used
    Given a .http file holds the request line "GET https://api.example.com/status HTTP/3"
    When the request is sent
    Then the request is sent over HTTP/3

  # Behaviour: HTTP-03
  Scenario: Origin-form URL takes its host from the Host header
    Given a .http file holds the request line "GET /status" and the header "Host: api.example.com"
    When the request is sent
    Then the server receives a GET request for /status on api.example.com

  # Behaviour: HTTP-04
  Scenario: Split URL lines are joined into one URL
    Given a .http file holds the request line "GET https://api.example.com" followed by the lines "/users" and "?page=2"
    When the request is sent
    Then the server receives a GET request for /users?page=2 on api.example.com

  # Behaviour: HTTP-05
  Scenario Outline: A URL without a scheme or an IPv6 host is accepted
    Given a .http file holds the request line "<line>"
    When the request is sent
    Then the server receives "<received>"
    Examples:
      | line | received |
      | GET api.example.com/status | a GET request for /status on api.example.com |
      | GET [::1]:8080/status | a GET request for /status on [::1]:8080 |

  Scenario: An asterisk target is sent with the Host header that names the server
    Given a .http file holds the request line "OPTIONS * HTTP/1.1" and the Host header that names the server
    When the request is sent
    Then the server receives an OPTIONS request with the target *

  # Behaviour: HTTP-06
  # Exemption(e2e): The inspect command shows the parsed URL without sending the request, so the end-to-end level reaches no process or network boundary beyond the integration binding; alternative-proof: tests/functional/behaviours/http-request-line_spec.lua
  @e2e-exempt
  Scenario: A lowercase method word is read as part of the URL
    Given a .http file holds the request line "get https://api.example.com/status"
    When the request is inspected
    Then the URL shown is "get%20https://api.example.com/status"

  # Behaviour: HTTP-07
  # Exemption(e2e): The listed name shows only in the request picker, which needs Telescope or Snacks that the pinned toolset does not install, so no end-to-end read is possible; alternative-proof: tests/functional/behaviours/http-request-line_spec.lua
  @e2e-exempt
  Scenario Outline: A ### line names the request that follows it
    Given a .http file holds the line "<heading>" followed by "GET https://api.example.com/status"
    When the requests in the file are listed
    Then the listed name of the request is "<name>"
    Examples:
      | heading | name |
      | ### Fetch the status | Fetch the status |
      | ### | GET https://api.example.com/status |

  # Behaviour: HTTP-08
  # Exemption(e2e): The name comment sets the name that run and references use, and it shows only in the request picker, which needs Telescope or Snacks, both absent here; alternative-proof: tests/functional/behaviours/http-request-line_spec.lua
  @e2e-exempt
  Scenario: A name comment sets the name that run and references use
    Given a .http file holds the comment "# @name login" above the request "POST https://api.example.com/login"
    When the requests in the file are listed
    Then the listed name of the request is "login"

  # Behaviour: HTTP-09
  Scenario: Comment lines are dropped above the body and kept inside it
    Given a POST request to https://api.example.com/notes with the header "Content-Type: text/plain" and the comment line "# draft note" above its body
    And the body lines "first", "// keep this" and "last"
    When the request is sent
    Then the server receives the body lines "first", "// keep this" and "last" and no "draft note" text

  # Behaviour: HTTP-10
  Scenario: A request line commented out with a hash is skipped
    Given a .http file holds only the line "# GET https://api.example.com/old"
    When the file is run
    Then no request is sent to api.example.com

  # Behaviour: HTTP-11
  Scenario Outline: A visual selection sends only the chosen request lines
    Given a <kind> buffer holds a request to "/one" and a request to "/two"
    And the lines of the request to "/two" are visually selected
    When the selection is sent
    Then only a request to "/two" is sent
    Examples:
      | kind |
      | .http file |
      | markdown file |
