Feature: GraphQL schema download
  Describes where a GraphQL schema is saved and what the user is told when a download runs.
  Each scenario states the file written, the headers sent or the message shown.

  # Behaviour: PROTO-30
  Scenario: The schema is saved under the host name next to the request file
    Given a GRAPHQL request to "https://api.example.com/graphql" in the file "/work/api/requests.http"
    When the GraphQL schema is downloaded
    Then the file "/work/api/api.example.com.graphql-schema.json" is written
    And a success message is logged

  # Behaviour: PROTO-31
  Scenario: The schema download sends the request headers and cookies
    Given a GRAPHQL request with the header "Authorization: Bearer token-123" and the cookie "session=abc"
    When the GraphQL schema is downloaded
    Then the server receives the Authorization header "Bearer token-123"
    And the server receives the cookie "session=abc"

  # Behaviour: PROTO-32
  Scenario Outline: A schema download that cannot run reports why
    Given <case>
    When the GraphQL schema is downloaded
    Then <outcome>

    Examples:
      | case                                       | outcome                                              |
      | the GraphQL server does not answer         | an error is logged that the download failed          |
      | the cursor is on a request that is not GRAPHQL | a warning is logged that it is not a GraphQL request |

  # Behaviour: PROTO-33
  Scenario Outline: The Rg keymap downloads the schema in http and rest files
    Given a buffer with the filetype "<filetype>" and a GRAPHQL request
    When the user presses the leader key, then R and g
    Then the GraphQL schema is downloaded

    Examples:
      | filetype |
      | http     |
      | rest     |

  # Behaviour: PROTO-34
  Scenario: A schema download that gets an HTTP error page is reported as failed
    Given the GraphQL server answers the schema request with status 500 and an HTML error page
    When the GraphQL schema is downloaded
    Then the download is reported as failed
    And no success message is logged
