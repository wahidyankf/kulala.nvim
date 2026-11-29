Feature: Client certificates and certificate verification
  Describes which client certificate, CA file and verification setting a request uses for a host.
  Each scenario states what the request presents or skips for one certificate setting.

  # Behaviour: PROTO-08
  Scenario Outline: Client certificate is chosen by host, host and port, or wildcard
    Given the certificates setting has an entry for "<entry>" with cert "client.crt" and key "client.key"
    When a request is sent to "<url>"
    Then the request presents the client certificate "client.crt"

    Examples:
      | entry                  | url                                |
      | localhost              | https://localhost/api              |
      | www.somewhere.com:8443 | https://www.somewhere.com:8443/api |
      | *.example.com         | https://api.example.com/items     |

  # Behaviour: PROTO-09
  Scenario: The cert file and key file are presented to the server
    Given the certificates setting has an entry for "localhost"
    And the entry has the cert file "/certs/localhost.crt" and the key file "/certs/localhost.key"
    When a request is sent to "https://localhost/api"
    Then the server receives the certificate from "/certs/localhost.crt"
    And the certificate is proved with the private key from "/certs/localhost.key"

  # Behaviour: PROTO-10
  Scenario: Certificate verification is skipped when verifyHostCertificate is false
    Given the environment "dev" sets verifyHostCertificate to false in its SSLConfiguration
    And the server at "https://localhost:8443" uses a self-signed certificate
    When a request is sent to "https://localhost:8443/api" in the environment "dev"
    Then the request completes and the response from the server is shown
    And no certificate error is shown

  # Behaviour: PROTO-97
  Scenario: A CA file and a certificate password from the entry are used
    Given the certificates setting has an entry for "api.example.com" with the cacert file "/certs/ca.pem"
    And the same entry has the cert file "/certs/client.crt", the key file "/certs/client.key" and the password "p4ss"
    When a request is sent to "https://api.example.com/items"
    Then the server certificate is checked against the CA file "/certs/ca.pem"
    And the client certificate is unlocked with the password "p4ss"
