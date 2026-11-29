Feature: OAuth access tokens for requests
  Describes the token a request sends from an OAuth configuration and when a stored token is reused.
  Each scenario states the token the server receives or the message the log shows.

  # Behaviour: PROTO-58
  Scenario Outline: The token variable sends the stored token or a newly acquired one
    Given <state>
    When a request with the header "Authorization: Bearer {{$auth.token("auth-id")}}" is sent
    Then the server receives <token>

    Examples:
      | state                                                  | token                                  |
      | a valid access token "stored-1" is saved for "auth-id" | the Bearer token "stored-1"            |
      | no token is saved for "auth-id"                        | a Bearer token that was just acquired  |

  # Behaviour: PROTO-59
  Scenario Outline: The ID token is sent when the ID token variable or setting is used
    Given the configuration "auth-id" holds the ID token "id-1" and the access token "access-1"
    And a request uses <source> for its Bearer token
    When the request is sent
    Then the server receives the Bearer token "id-1"

    Examples:
      | source                                                |
      | the idToken variable of "auth-id"                     |
      | the token variable of "auth-id" with Use ID Token true |

  # Behaviour: PROTO-60
  Scenario: An expired access token is refreshed before the request is sent
    Given the access token for "auth-id" expired 5 minutes ago
    And a refresh token is saved for "auth-id"
    When a request using the token variable of "auth-id" is sent
    Then the access token is refreshed before the request is sent
    And the server receives the refreshed access token

  # Behaviour: PROTO-61
  Scenario: Acquire Automatically false sends a stored token and asks for no new token
    Given "Acquire Automatically" is false for "auth-id"
    And the access token "stored-1" is saved for "auth-id"
    When a request using the token variable of "auth-id" is sent
    Then the server receives the Bearer token "stored-1"
    And no token is requested from the Token URL

  # Behaviour: PROTO-62
  Scenario: A token variable with an unknown configuration name logs an error
    Given no authentication configuration named "missing-id" exists
    When a request using the token variable of "missing-id" is sent
    Then the log shows "Auth config key not found."

  # Behaviour: PROTO-63
  Scenario: A missing required field is named with its configuration id in the log
    Given the configuration "auth-id" uses the grant type "Client Credentials" and has no Token URL
    When a request using the token variable of "auth-id" is sent
    Then the log names the missing field "Token URL"
    And the log names the configuration "auth-id"

  # Behaviour: PROTO-64
  Scenario: The password grant exchanges the username and password for a token
    Given the configuration "auth-id" uses the grant type "Password" with the username "alice" and the password "s3cret"
    And the Token URL is "https://auth.example.com/token"
    When a request using the token variable of "auth-id" is sent
    Then the token request sends the username "alice" and the password "s3cret"
    And the server receives the access token returned by the Token URL

  # Behaviour: PROTO-65
  Scenario Outline: Client Credentials sends the client secret as configured
    Given the configuration "auth-id" uses the grant type "Client Credentials" with the Client Secret "s3cret"
    And the Client Credentials setting is "<method>"
    When a request using the token variable of "auth-id" is sent
    Then the token request <result>

    Examples:
      | method  | result                                           |
      | basic   | sends the secret in a Basic authorization header |
      | in body | sends the secret in the request body             |
      | none    | sends no client secret                           |

  # Behaviour: PROTO-65
  Scenario Outline: The Password grant sends the client secret as configured
    Given the configuration "auth-id" uses the grant type "Password" with the username "alice", the password "hunter2" and the Client Secret "s3cret"
    And the Client Credentials setting is "<method>"
    When a request using the token variable of "auth-id" is sent
    Then the token request <result>

    Examples:
      | method  | result                                           |
      | basic   | sends the secret in a Basic authorization header |
      | in body | sends the secret in the request body             |
      | none    | sends no client secret                           |

  # Behaviour: PROTO-66
  Scenario Outline: The jwt method sends a signed JWT unless an Assertion is set
    Given the configuration "auth-id" uses the grant type "Client Credentials" with the method "jwt"
    And the JWT object uses the algorithm HS256 with the Client Secret "s3cret"
    And <assertion>
    When a request using the token variable of "auth-id" is sent
    Then the token request sends <sent>

    Examples:
      | assertion                       | sent                                           |
      | no Assertion is set             | a JWT signed with the Client Secret            |
      | the Assertion is "my-assertion" | the value "my-assertion" in place of a new JWT |

  # Behaviour: PROTO-67
  Scenario Outline: A JWT without its signing key logs a key not found message
    Given the configuration "auth-id" has a JWT object with the algorithm <alg>
    And no <key> is set for "auth-id"
    When a request using the token variable of "auth-id" is sent
    Then the log shows a message that the key was not found

    Examples:
      | alg   | key           |
      | RS256 | private_key   |
      | HS256 | Client Secret |

  # Behaviour: PROTO-68
  Scenario: The implicit grant returns the access token from the redirect
    Given the configuration "auth-id" uses the grant type "Implicit"
    And the browser is redirected with the access token "implicit-1" in the URL fragment
    When a request using the token variable of "auth-id" is sent
    Then the server receives the Bearer token "implicit-1"
