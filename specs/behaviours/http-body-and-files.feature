Feature: HTTP request body and files
  How the text after a blank line becomes the request body, including files, form data and GraphQL.
  Each scenario sends a request and checks the body and Content-Type that the server receives.

  # Behaviour: HTTP-19
  Scenario: Missing Content-Type is not inferred when infer_content_type is false
    Given the option infer_content_type is false
    And a POST request with the body {"name": "kulala"} and no Content-Type header
    When the request is sent
    Then the server receives no Content-Type header

  # Behaviour: HTTP-20
  Scenario: A body with no Content-Type header is sent without a Content-Type header
    Given a POST request with the body "hello world" and no Content-Type header
    When the request is sent
    Then the server receives the body "hello world" and no Content-Type header

  # Behaviour: HTTP-21
  Scenario: Text after one blank line is sent as the request body
    Given a POST request with the header "Content-Type: application/json"
    And the body {"name": "kulala"} after one blank line
    When the request is sent
    Then the server receives the body {"name": "kulala"}

  # Behaviour: HTTP-22
  Scenario Outline: A less-than file reference sends the file as the body
    Given a POST request whose body is "< ./<name>"
    And the file <name> is <state>
    When the request is sent
    Then the server receives <received>
    Examples:
      | name | state | received |
      | payload.json | present with the content {"id": 1} | the body {"id": 1} |
      | missing.json | absent | the body text "< [file not found]" followed by its absolute path |

  # Behaviour: HTTP-23
  Scenario: Variables inside an included JSON file are replaced
    Given the file data.json holds {"user": "{{userName}}"}
    And the variable userName is set to ada
    And a POST request whose body is "< ./data.json"
    When the request is sent
    Then the server receives the body {"user": "ada"}

  # Behaviour: HTTP-24
  Scenario Outline: Relative paths in file references and run lines start from the .http folder
    Given the .http file sits in the folder /work/api
    And the file /work/api/payload.json holds {"id": 2} and the file /work/api/other.http holds one request
    And the .http file holds <setup>
    When the file is run
    Then <outcome>
    Examples:
      | setup | outcome |
      | a POST request whose body is "< ./payload.json" | the server receives the body {"id": 2} |
      | a line "run ./other.http" before a request | the requests in /work/api/other.http are run |

  # Behaviour: HTTP-25
  Scenario: Form lines are joined into one urlencoded body
    Given a POST request with the header "Content-Type: application/x-www-form-urlencoded"
    And the form lines "name=kulala&" and "lang=lua"
    When the request is sent
    Then the server receives the body "name=kulala&lang=lua"

  # Behaviour: HTTP-26
  Scenario: A multipart body is sent with CRLF line endings
    Given a POST request with a multipart/form-data body that has the text field "title" with the value "hello"
    When the request is sent
    Then every line of the body the server receives ends with CRLF

  # Behaviour: HTTP-27
  Scenario Outline: GraphQL requests send the query and variables as JSON
    Given a request <form> to https://api.example.com/graphql
    And the query "query { user { name } }" with the variables {"id": 3}
    When the request is sent
    Then the server receives a JSON body with the query "query { user { name } }" and the variables {"id": 3}
    Examples:
      | form |
      | that uses the GRAPHQL method |
      | that is a POST with the header X-Request-Type: GraphQL |
