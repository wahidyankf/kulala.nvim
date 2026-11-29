Feature: Authorization header forms on requests
  Describes what the server receives for each form of the Authorization header.
  Each scenario states the credentials or headers sent for one form.

  # Behaviour: PROTO-01
  Scenario: Basic user and password are sent Base64 encoded
    Given a request with the header "Authorization: Basic alice:s3cret"
    When the request is sent
    Then the server receives the header "Authorization: Basic YWxpY2U6czNjcmV0"
    And the server receives no header that contains the text "alice:s3cret"

  # Behaviour: PROTO-02
  Scenario: A Base64 Basic value is sent unchanged
    Given a request with the header "Authorization: Basic YWxpY2U6czNjcmV0"
    When the request is sent
    Then the server receives the header "Authorization: Basic YWxpY2U6czNjcmV0" as written

  # Behaviour: PROTO-03
  Scenario: Digest user and password answer the digest challenge of the server
    Given a request with the header "Authorization: Digest alice:s3cret"
    And the server answers requests with a digest authentication challenge
    When the request is sent
    Then the request is authenticated as the user "alice" with the password "s3cret"
    And the response from the server is shown

  # Behaviour: PROTO-04
  Scenario: NTLM user and password answer the NTLM challenge of the server
    Given a request with the header "Authorization: NTLM alice:s3cret"
    And the server answers requests with an NTLM authentication challenge
    When the request is sent
    Then the request is authenticated as the user "alice" with the password "s3cret"
    And the response from the server is shown

  # Behaviour: PROTO-05
  # Exemption(e2e): A bare Negotiate header uses the default credentials of the user session, which need a Kerberos ticket from a KDC that this host does not run; alternative-proof: tests/functional/behaviours/proto-authorization_spec.lua
  @e2e-exempt
  Scenario: A bare Negotiate header uses the default credentials of the session
    Given a request with the header "Authorization: Negotiate"
    And the server answers requests with a Negotiate authentication challenge
    When the request is sent
    Then the request is authenticated with the default credentials of the user session
    And the response from the server is shown

  # Behaviour: PROTO-06
  Scenario: AWS credentials with a session token sign the request
    Given a request with an AWS Authorization header that has the key id "exampleKeyId" and the secret "exampleSecret"
    And the AWS header has the session token "exampleToken", region us-east-1 and service s3
    When the request is sent
    Then the request carries an AWS Signature Version 4 signature for region us-east-1 and service s3
    And the server receives the header "x-amz-security-token: exampleToken"

  # Behaviour: PROTO-07
  Scenario: Variables in the Authorization header are replaced before sending
    Given the variable Username is "alice" and the variable Password is "s3cret"
    And a request with the header "Authorization: Basic {{Username}}:{{Password}}"
    When the request is sent
    Then the server receives the header "Authorization: Basic YWxpY2U6czNjcmV0"

  # Behaviour: PROTO-98
  Scenario: An AWS header with only a key and secret signs the request without an error
    Given a request with the header "Authorization: AWS exampleKeyId exampleSecret"
    When the request is sent
    Then the request carries an AWS Signature Version 4 signature
    And no error is shown
