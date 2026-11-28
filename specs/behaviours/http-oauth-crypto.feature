Feature: HTTP OAuth PKCE and JWT signing
  How PKCE code challenges and JWT signatures are produced for OAuth requests.
  Each scenario checks the value produced for a verifier or a token, or the error logged for an unsupported setting.

  # Behaviour: HTTP-95
  Scenario Outline: PKCE challenge uses S256 by default and plain returns the verifier unchanged
    Given the PKCE code challenge method is <method>
    And the code verifier is test-verifier
    When the code challenge is created
    Then the code challenge <challenge>
    Examples:
      | method | challenge |
      | not set | is the base64url SHA-256 hash of the verifier |
      | plain | is the verifier unchanged |

  # Behaviour: HTTP-96
  Scenario Outline: An unsupported PKCE method or JWT algorithm logs an error
    Given <setting>
    When the OAuth request is built
    Then an error is logged
    Examples:
      | setting |
      | the PKCE code challenge method is XYZ |
      | the JWT algorithm is ES999 |

  # Behaviour: HTTP-97
  Scenario Outline: JWT is signed with HS256 or RS256
    Given a JWT is to be signed with the algorithm <algorithm>
    When the token is signed
    Then the token header names the algorithm <algorithm>
    Examples:
      | algorithm |
      | HS256 |
      | RS256 |
