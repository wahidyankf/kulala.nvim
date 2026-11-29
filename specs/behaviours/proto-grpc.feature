Feature: gRPC requests through grpcurl
  Describes the call a GRPC request makes, the metadata and flags it passes, and the reply shown.
  Each scenario states what the call sends or what the response shows.

  # Behaviour: PROTO-35
  # Exemption(e2e): The GRPC line calls the method through the grpcurl binary, which the pinned toolset does not install, so no call reaches the server and the body is never sent; alternative-proof: tests/functional/grpc_spec.lua
  @e2e-exempt
  Scenario: A GRPC line calls the method with the address and the JSON body
    Given a GRPC request to "localhost:50051" for the method "helloworld.Greeter/SayHello"
    And the request body {"name": "world"}
    When the request is run
    Then the call is made to "localhost:50051" for "helloworld.Greeter/SayHello"
    And the call sends the body {"name": "world"}

  # Behaviour: PROTO-36
  # Exemption(e2e): The describe command asks the grpcurl binary for the service description, which the pinned toolset does not install, so no description comes back from the server; alternative-proof: tests/functional/behaviours/proto-grpc_spec.lua
  @e2e-exempt
  Scenario: The describe command returns the service description as the response
    Given a GRPC request with the command "describe" for the service "helloworld.Greeter"
    When the request is run
    Then the response shows the description of the service "helloworld.Greeter"

  # Behaviour: PROTO-37
  # Exemption(e2e): The list command asks the grpcurl binary for the services on the server, and the pinned toolset does not install grpcurl to make that call; alternative-proof: tests/functional/behaviours/proto-grpc_spec.lua
  @e2e-exempt
  Scenario: The list command runs without a method name and returns the services
    Given a GRPC request on "localhost:50051" with the command "list" and no method name
    When the request is run
    Then the response lists the services that the server offers

  # Behaviour: PROTO-38
  # Exemption(e2e): Request headers reach the server as gRPC metadata only through a grpcurl call, and the pinned toolset does not install grpcurl to make the call; alternative-proof: tests/functional/grpc_spec.lua
  @e2e-exempt
  Scenario: Request headers are sent as gRPC metadata
    Given a GRPC request with the header "x-api-key: key-42"
    When the request is run
    Then the call carries the metadata "x-api-key" with the value "key-42"

  # Behaviour: PROTO-39
  # Exemption(e2e): The grpc import-path flag is passed to a grpcurl call, which the pinned toolset does not install, so the call with that import path never starts; alternative-proof: tests/functional/grpc_spec.lua
  @e2e-exempt
  Scenario: A grpc flag in the request metadata is passed to the call
    Given a GRPC request with the metadata "# @grpc-import-path ../protos"
    When the request is run
    Then the call uses the import path "../protos"

  # Behaviour: PROTO-40
  # Exemption(e2e): The grpc-plaintext metadata turns TLS off for a grpcurl call, which the pinned toolset does not install, so no plaintext call is ever made; alternative-proof: tests/functional/grpc_spec.lua
  @e2e-exempt
  Scenario: The grpc-plaintext metadata makes the call without TLS
    Given a GRPC request on "localhost:50051" with the metadata "# @grpc-plaintext"
    When the request is run
    Then the call is made without TLS

  # Behaviour: PROTO-41
  # Exemption(e2e): Flags in the Shared block reach each grpcurl call in the file, and the pinned toolset does not install grpcurl to make the two plaintext calls; alternative-proof: tests/functional/behaviours/proto-grpc_spec.lua
  @e2e-exempt
  Scenario: Flags in the Shared block apply to every GRPC request in the file
    Given a Shared block with the metadata "# @grpc-plaintext"
    And two GRPC requests on "localhost:50051" in the same file
    When both requests are run
    Then both calls are made without TLS

  # Behaviour: PROTO-42
  # Exemption(e2e): Variables in the GRPC line are replaced before a grpcurl call is made, and the pinned toolset does not install grpcurl, so no call reaches the server; alternative-proof: tests/functional/grpc_spec.lua
  @e2e-exempt
  Scenario: Variables in the GRPC line are replaced before the call
    Given the variable address is "localhost:50051" and the variable service is "helloworld.Greeter"
    And a GRPC request on the line "GRPC {{address}} {{service}}/SayHello"
    When the request is run
    Then the call is made to "localhost:50051" for "helloworld.Greeter/SayHello"

  # Behaviour: PROTO-43
  # Exemption(e2e): The gRPC response content type depends on the outcome of a grpcurl call, and the pinned toolset does not install grpcurl to produce either outcome; alternative-proof: tests/functional/behaviours/proto-grpc_spec.lua
  @e2e-exempt
  Scenario Outline: A gRPC response has a content type that depends on the outcome
    Given a GRPC request whose call <outcome>
    When the request is run
    Then the response has the content type "<content_type>"

    Examples:
      | outcome             | content_type      |
      | returns a reply     | application/json  |
      | fails with an error | kulala/grpc_error |

  # Behaviour: PROTO-44
  Scenario Outline: A global flag in request metadata logs a deprecation warning
    Given a request with the metadata "<flag>"
    When the request is run
    Then a deprecation warning is logged for the flag

    Examples:
      | flag                   |
      | @curl-global-insecure  |
      | @grpc-global-plaintext |
