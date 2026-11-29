Feature: HTTP authentication and TLS
  How configured credentials and certificates change the outgoing request.
  Each scenario sends a request to a test server and checks the authentication or TLS result it sees.

  # Behaviour: HTTP-15
  # Exemption(e2e): Negotiate needs a Kerberos ticket from a KDC, which this host does not run; no token is sent; alternative-proof: tests/functional/behaviours/http-auth-and-tls_spec.lua
  @e2e-exempt
  Scenario Outline: Basic, Digest, NTLM, Negotiate and AWS auth are sent as curl auth flags
    Given a request to https://api.example.com/private with <scheme> auth configured with a user and a secret
    When the request is sent
    Then the outgoing request authenticates with the <scheme> scheme
    Examples:
      | scheme |
      | Basic |
      | Digest |
      | NTLM |
      | Negotiate |
      | AWS |

  # Behaviour: HTTP-16
  Scenario: verifyHostCertificate false lets a request reach a host with an untrusted certificate
    Given the SSL configuration sets verifyHostCertificate to false for api.example.com
    And api.example.com presents a self-signed certificate
    When the request is sent
    Then the response is received without a certificate error

  # Behaviour: HTTP-17
  Scenario: Configured certificates are presented only to their own host
    Given a client certificate, a key and a CA file are configured for api.example.com
    When a request is sent to api.example.com and another request is sent to other.example.com
    Then the client certificate is presented to api.example.com only
