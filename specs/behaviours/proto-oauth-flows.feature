Feature: OAuth grant flow steps
  Describes what the user sees and what the browser or server receives during an OAuth grant flow.
  Each scenario states one step of a flow.

  # Behaviour: PROTO-69
  Scenario: The Authorization Code grant opens the browser and waits for the redirect
    Given the configuration "auth-id" uses the grant type "Authorization Code"
    And the Auth URL is "https://auth.example.com/authorize"
    When a request using the token variable of "auth-id" is sent
    Then the browser opens the Auth URL
    And the request waits for the redirect before it is sent

  # Behaviour: PROTO-70
  Scenario: The device flow shows the user code, copies it, and polls for the token
    Given the configuration "auth-id" uses the grant type "Device Authorization"
    And the device server gives the user code "ABCD-EFGH"
    When a request using the token variable of "auth-id" is sent
    Then the buffer shows the user code "ABCD-EFGH"
    And the user code is copied to the clipboard
    And the Token URL is polled until the token is returned

  # Behaviour: PROTO-71
  Scenario: A device flow that is never approved logs a timeout
    Given the configuration "auth-id" uses the grant type "Device Authorization"
    And the user never approves the device code
    When a request using the token variable of "auth-id" is sent
    Then the log shows "Timeout acquiring device token"

  # Behaviour: PROTO-72
  Scenario: A Response Type setting is added to the authorization request
    Given the configuration "auth-id" uses the grant type "Authorization Code" with the Response Type "id_token token"
    When a request using the token variable of "auth-id" is sent
    Then the browser opens the Auth URL with response_type set to "id_token token"

  # Behaviour: PROTO-73
  Scenario: PKCE sends a code challenge that matches the code verifier in the token request
    Given the configuration "auth-id" uses the grant type "Authorization Code" with PKCE set to true
    When a request using the token variable of "auth-id" is sent
    Then the authorization request carries a code challenge
    And the code challenge is the S256 hash of the code verifier sent in the token request

  # Behaviour: PROTO-74
  Scenario Outline: A custom parameter is sent only in the requests its Use setting names
    Given the configuration "auth-id" has the custom request parameter "audience"
    And the parameter value is "https://my-audience.example"
    And the parameter has the Use setting "<use>"
    And the configuration has the custom header "X-Tenant" with the value "acme"
    When a request using the token variable of "auth-id" is sent
    Then the parameter "audience" is sent in <requests>
    And the header "X-Tenant: acme" is sent with every OAuth request

    Examples:
      | use              | requests                                        |
      | Everywhere       | the authorization request and the token request |
      | In Auth Request  | the authorization request only                  |
      | In Token Request | the token request only                          |

  # Behaviour: PROTO-75
  Scenario: Revoke calls the Revoke URL and removes the stored token data
    Given the configuration "auth-id" has the Revoke URL "https://auth.example.com/revoke"
    And the access token "access-1" and a refresh token are saved in http-client.private.env.json
    When the user revokes the token in the Authentication Manager
    Then the Revoke URL is called with the access token "access-1"
    And the token data is removed from http-client.private.env.json

  # Behaviour: PROTO-76
  Scenario Outline: A token without expires_in gets a lifetime of 10 seconds for every grant type
    Given the configuration "auth-id" uses the grant type "<grant>"
    And the token response has no expires_in value
    When the token is acquired
    Then the saved token expires 10 seconds after it was received

    Examples:
      | grant                |
      | Authorization Code   |
      | Client Credentials   |
      | Device Authorization |
      | Implicit             |
      | Password             |

  # Behaviour: PROTO-100
  Scenario: Ctrl-C ends a device poll that is still waiting for the token server
    Given the configuration "auth-id" uses the grant type "Device Authorization"
    And the token request of the device poll has not been answered
    When the user presses Ctrl-C
    Then the log shows "Cancelling token acquisition for config: auth-id"
    And no Lua error is shown

  # Behaviour: PROTO-100
  Scenario: A token request after a Ctrl-C starts clean and gets its token
    Given the configuration "auth-id" uses the grant type "Device Authorization"
    And the token request of the device poll has not been answered
    When the user presses Ctrl-C
    And a request using the token variable of "auth-id" is sent again
    Then the token request in flight is ended
    And the next device poll gets the access token after one pending answer
