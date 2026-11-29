Feature: Crypto helpers for Lua request scripts
  Describes the JWT, PKCE and Base64 helpers that a Lua request script or library caller gets.
  Each scenario states the value returned or the message logged.

  # Behaviour: PROTO-90
  Scenario: A library caller gets a signed JWT with three parts separated by dots
    Given a header with alg "HS256" and typ "JWT", the payload {"sub": "alice"} and the key "s3cret"
    When a library caller encodes the JWT
    Then the result has three parts separated by dots, for the header, the payload and the signature
    And the signature is the HMAC-SHA256 of the header and payload with the key "s3cret"

  # Behaviour: PROTO-91
  Scenario: A library caller gets a random URL-safe PKCE verifier each time
    When a library caller asks for a PKCE verifier twice
    Then each verifier is 43 characters long
    And each verifier uses only letters, digits, hyphen and underscore
    And the two verifiers are different

  # Behaviour: PROTO-92
  Scenario Outline: A library caller gets the PKCE challenge for the chosen method
    Given the PKCE verifier "abc123"
    When a library caller asks for the challenge with the method "<method>"
    Then the challenge is <challenge>

    Examples:
      | method | challenge                                               |
      | S256   | the URL-safe Base64 of the SHA-256 hash of the verifier |
      | Plain  | the verifier itself                                     |

  # Behaviour: PROTO-93
  # Exemption(integration): the method is refused in-process before any file, process or buffer is reached, so no integration boundary exists at that level; alternative-proof: tests/unit/behaviours/proto-crypto_spec.lua
  @integration-exempt
  Scenario: An unsupported PKCE method logs an error that names the method
    When a library caller asks for a challenge with the method "SHA-512"
    Then the log shows "Unsupported PKCE method" followed by the method name

  # Behaviour: PROTO-94
  Scenario: A missing openssl is reported as an openssl failure, not a read error
    Given openssl cannot be run
    When a library caller asks for a PKCE verifier
    Then the log names openssl as the command that failed
    And the log does not say that the random bytes could not be read

  # Behaviour: PROTO-95
  Scenario: An HS256 key with quotes and dollar signs still gives the correct signature
    Given a header with alg "HS256" and typ "JWT", the payload {"sub": "alice"} and the key 'a"b$c'
    When a library caller encodes the JWT
    Then the signature is the HMAC-SHA256 of the header and payload with the key 'a"b$c'

  # Behaviour: PROTO-96
  # Exemption(integration): the Base64 helpers are pure string functions, so no file, process, buffer or socket is reached at that level; alternative-proof: tests/unit/behaviours/proto-crypto_spec.lua
  @integration-exempt
  Scenario Outline: A library caller can Base64 encode text in standard or URL-safe form
    Given the input text "??>"
    When a library caller asks for the <form> Base64 of the input
    Then the result is "<output>"

    Examples:
      | form     | output |
      | standard | Pz8+   |
      | URL-safe | Pz8-   |
