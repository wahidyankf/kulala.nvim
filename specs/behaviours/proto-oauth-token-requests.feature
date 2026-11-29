Feature: OAuth token request options and failures
  Describes what a token request sends, how its values are encoded and what the user sees when it fails.
  Each scenario states one visible result of a token request.

  # Behaviour: PROTO-11
  Scenario: additional_curl_options also apply to OAuth requests
    Given additional_curl_options includes "--insecure"
    When the token is acquired for the configuration "auth-id"
    Then the token request skips certificate verification

  # Behaviour: PROTO-83
  Scenario: A failed token request reports one failure and no timeout 30 seconds later
    Given the Token URL "https://auth.example.com/token" refuses connections
    When the token is acquired for the configuration "auth-id"
    Then the log shows the token request failure once
    And no "Request timeout" message is shown 30 seconds later

  # Behaviour: PROTO-84
  Scenario: A failed token request does not log the password or the client secret
    Given the configuration "auth-id" uses the grant type "Password" with the Client Secret "s3cret"
    And the password is "hunter2"
    And the Token URL "https://auth.example.com/token" refuses connections
    When the token is acquired for the configuration "auth-id"
    Then the log shows the token request failure
    And the log does not contain "s3cret" or "hunter2"

  # Behaviour: PROTO-85
  Scenario: Client ID and client secret are URL encoded in the token request body
    Given the configuration "auth-id" uses the grant type "Client Credentials" with the method "in body"
    And the Client ID is "id&x" and the Client Secret is "a&b=c"
    When the token is acquired for the configuration "auth-id"
    Then the token request body contains "client_id=id%26x"
    And the token request body contains "client_secret=a%26b%3Dc"

  # Behaviour: PROTO-85
  Scenario: Username and password are form encoded in the password grant token request body
    Given the configuration "auth-id" uses the grant type "Password" with the username "user@example.com" and the password "p&ss w+rd=%"
    And the Client ID is "client-1" and the Client Secret is "s3cret"
    When the token is acquired for the configuration "auth-id"
    Then the token request body is "client_id=client-1&username=user%40example.com&password=p%26ss%20w%2Brd%3D%25&grant_type=password"

  # Behaviour: PROTO-85
  Scenario: Scope and custom request parameters are form encoded in the token request body
    Given the configuration "auth-id" uses the grant type "Password" with the username "alice" and the password "hunter2"
    And the Client ID is "client-1" and the Client Secret is "s3cret"
    And the Scope is "read & write"
    And the custom request parameter "audience" is "https://api.example.com/?a=1" for every request
    When the token is acquired for the configuration "auth-id"
    Then the token request body contains "&scope=read%20%26%20write"
    And the token request body contains "&audience=https%3A%2F%2Fapi.example.com%2F%3Fa%3D1"

  # Behaviour: PROTO-85
  Scenario: Client ID and client secret are form encoded in the Basic authorization header
    Given the configuration "auth-id" uses the grant type "Client Credentials" with the method "basic"
    And the Client ID is "id&x" and the Client Secret is "a&b=c"
    When the token is acquired for the configuration "auth-id"
    Then the token request has the Basic authorization header of "id%26x:a%26b%3Dc"

  # Behaviour: PROTO-86
  Scenario: Revoking without a Client Secret key shows a message, not a Lua error
    Given the configuration "auth-id" has no Client Secret key
    And the access token "access-1" is saved for "auth-id"
    When the user revokes the token in the Authentication Manager
    Then no Lua error is shown
    And the outcome of the revoke is reported to the user
