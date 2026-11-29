Feature: OAuth redirect listener on localhost
  Describes the local listener that receives the OAuth redirect and the page the browser sees.
  Each scenario states the port used, the page shown or the reply given.

  # Behaviour: PROTO-55
  Scenario Outline: The redirect listener binds to the Redirect URL port or to 8080
    Given the Redirect URL is "<redirect_url>"
    And port <port> on 127.0.0.1 is <state>
    When the authorization redirect is awaited
    Then <result>

    Examples:
      | redirect_url             | port | state | result                                                  |
      | http://localhost:1234/cb | 1234 | free  | the listener accepts redirects on 127.0.0.1 port 1234   |
      | http://localhost:1234/cb | 1234 | taken | a warning says the listener could not bind to port 1234 |

  Scenario: The redirect listener reports port 8080 as taken when the Redirect URL has no port
    Given another program holds port 8080
    And the Redirect URL is "http://localhost/cb"
    When the authorization redirect is awaited
    Then a warning says the TCP server failed to bind or listen on 127.0.0.1 port 8080

  # Exemption(integration): A real run needs the fixed host-wide port 8080 free, which a shared machine cannot be assumed to give, and no setting can move that port; alternative-proof: tests/unit/behaviours/proto-oauth-redirect_spec.lua
  @integration-exempt
  # Exemption(e2e): A real run needs the fixed host-wide port 8080 free, which a shared machine cannot be assumed to give, and no setting can move that port; alternative-proof: tests/unit/behaviours/proto-oauth-redirect_spec.lua
  @e2e-exempt
  Scenario: The redirect listener binds to 8080 when the Redirect URL has no port
    Given the Redirect URL is "http://localhost/cb"
    And port 8080 on 127.0.0.1 is free
    When the authorization redirect is awaited
    Then the listener binds to 127.0.0.1 port 8080 and accepts redirects there

  # Behaviour: PROTO-56
  # Exemption(e2e): The redirect page runs JavaScript in a browser to read the URL fragment, and no pinned tool or e2e test starts one, so no run can load it; alternative-proof: tests/functional/behaviours/proto-oauth-redirect_spec.lua
  @e2e-exempt
  Scenario Outline: The redirect page passes on a token or says none was found
    Given the browser opens the redirect page with <location>
    When the page loads
    Then <result>

    Examples:
      | location                          | result                                                   |
      | the fragment "#access_token=abc1" | the browser goes to the listener with access_token=abc1  |
      | no URL fragment                   | the page shows "No access token found in URL fragment."  |

  # Behaviour: PROTO-57
  Scenario Outline: A redirect with a code is confirmed and any other redirect gets OK
    Given the local listener receives a redirect with the query "<query>"
    When the listener answers the browser
    Then the browser sees <answer>

    Examples:
      | query       | answer                         |
      | code=abc123 | the text "Code/Token received" |
      | state=xyz   | the text "OK"                  |
