Feature: GraphQL request bodies
  Describes the request the server receives for a GRAPHQL request and the query text in it.
  Each scenario states what the server receives for one request form.

  # Behaviour: PROTO-25
  Scenario: A GRAPHQL request is sent as a POST with a JSON content type
    Given a GRAPHQL request to "https://api.example.com/graphql"
    And the query "query Query { allFilms { films { title } } }"
    When the request is sent
    Then the server receives a POST request
    And the Content-Type header is application/json

  # Behaviour: PROTO-26
  Scenario: The query and the variables are sent in one JSON object
    Given a GRAPHQL request with the query "query Person($id: ID) { person(personID: $id) { name } }"
    And the variables line {"id": 1}
    When the request is sent
    Then the server receives one JSON object
    And the object has the query text under "query" and the variables {"id": 1} under "variables"

  # Behaviour: PROTO-27
  Scenario Outline: A deprecated GraphQL marker still makes the request a GraphQL request
    Given a request that uses <marker> and has the query "query Query { allFilms { films { title } } }"
    When the request is sent
    Then the server receives a JSON body with a "query" field

    Examples:
      | marker                               |
      | the header "X-REQUEST-TYPE: GraphQL" |
      | the @graphql directive               |

  # Behaviour: PROTO-28
  Scenario: Comments after a hash sign are removed from the query text
    Given a GRAPHQL request whose query has the line "allFilms { # every film in the list"
    When the request is sent
    Then the query text the server receives contains "allFilms {"
    And the query text the server receives does not contain "every film in the list"

  # Behaviour: PROTO-29
  Scenario: A body that starts with a brace is sent without JSON wrapping
    Given a GRAPHQL request whose body starts with the line "{ allFilms { films { title } } }"
    When the request is sent
    Then the server receives the body text as written
    And the server receives no JSON object with a "query" field
