Feature: Kulala CLI and Lua export to a Postman collection
  Describes the export command and the Lua import and export functions, which write a Postman collection.
  Each scenario exports one file or folder and checks the written collection or the printed message.

  # Behaviour: CLI-34
  Scenario Outline: The export command writes a JSON collection beside a file or inside a folder
    Given the folder "work" holds "requests.http" with one request
    When kulala_cli runs the export command on <input>
    Then the collection is written to <written>
    Examples:
      | input | written |
      | work/requests.http | work/requests.json |
      | work | work/work.json |

  # Behaviour: CLI-35
  Scenario: A folder export collects top-level .http and .rest files and reads at most 1000
    Given the folder "api" holds "a.http" and "b.rest", each with one request
    And the folder "api" holds a subfolder "nested" with "c.http" that has one request
    When kulala_cli runs the export command on the folder "api"
    Then the collection holds the requests of "a.http" and "b.rest"
    And the requests of "nested/c.http" are not in the collection
    And the search for files in the folder stops at 1000 files

  # Behaviour: CLI-36
  Scenario: The exported JSON is written as one compact line
    Given "requests.http" holds one request
    When kulala_cli runs the export command on "requests.http"
    Then "requests.json" holds valid JSON
    And "requests.json" has no line breaks

  # Behaviour: CLI-37
  Scenario: A path that does not exist is named in a message
    When kulala_cli runs the export command on "missing.http"
    Then the output shows "Folder/File not found:" followed by the path of "missing.http"

  # Behaviour: CLI-38
  Scenario: After a successful export the output names the written collection
    Given "requests.http" holds one request
    When kulala_cli runs the export command on "requests.http"
    Then the output shows "Exported collection:" followed by the path of "requests.json"

  # Behaviour: CLI-40
  Scenario: Each request becomes a Postman item with its name, method, URL and headers
    Given "requests.http" holds a POST request named "Create user" to "https://api.example.com/users"
    And the request has the header "Accept: application/json"
    When kulala_cli runs the export command on "requests.http"
    Then the collection holds an item named "Create user"
    And the item has the method POST, the URL "https://api.example.com/users" and the header Accept

  # Behaviour: CLI-41
  Scenario: Query string pairs become parameters and a repeated key joins its values with commas
    Given "requests.http" holds a GET request to "https://api.example.com/search?tag=a&tag=b&size=10"
    When kulala_cli runs the export command on "requests.http"
    Then the item has the query parameter tag with the value "a,b"
    And the item has the query parameter size with the value "10"

  # Behaviour: CLI-42
  Scenario: A form-encoded body becomes a list of urlencoded fields
    Given "requests.http" holds a POST request with the header "Content-Type: application/x-www-form-urlencoded"
    And the request body is "name=ann&role=admin"
    When kulala_cli runs the export command on "requests.http"
    Then the body mode of the item is urlencoded
    And the body holds the field name with the value "ann" and the field role with the value "admin"

  # Behaviour: CLI-43
  Scenario: Multipart text parts are exported and a file part keeps only its file name
    Given "requests.http" holds a multipart POST with the text part "title" set to "hello"
    And the multipart POST has the file part "avatar" from "./img/photo.png"
    When kulala_cli runs the export command on "requests.http"
    Then the body mode of the item is formdata
    And the text part title holds the value "hello"
    And the file part avatar keeps only the file name "photo.png"

  # Behaviour: CLI-44
  Scenario: A GraphQL request is exported in graphql mode with the method POST
    Given "requests.http" holds a GraphQL request to "https://api.example.com/graphql" with the query "{ users { id } }"
    When kulala_cli runs the export command on "requests.http"
    Then the body mode of the item is graphql
    And the method of the item is POST

  # Behaviour: CLI-45
  Scenario: Only Basic and Bearer authorization is exported and other authorization headers are lost
    Given "requests.http" holds a GET request with "Authorization: Bearer abc123"
    And "requests.http" holds a GET request with "Authorization: Digest user=ann"
    When kulala_cli runs the export command on "requests.http"
    Then the first item has bearer auth with the token "abc123"
    And the second item has no auth and no Authorization header

  # Behaviour: CLI-45
  Scenario: An OAuth2 or Digest authorization header is exported as No Auth and its header is dropped
    Given "requests.http" holds a GET request with "Authorization: OAuth2 token=abc123"
    And "requests.http" holds a GET request with "Authorization: Digest user=ann"
    When kulala_cli runs the export command on "requests.http"
    Then the first item has the auth type noauth and no Authorization header
    And the second item has the auth type noauth and no Authorization header

  # Behaviour: CLI-46
  Scenario: Variables used by the requests of a file are exported with their environment values
    Given the environment "dev" sets base_url to "https://dev.example.com" and token to "abc"
    And "requests.http" holds a GET request to "{{base_url}}/users" and then a POST request with the body "{{token}}"
    When kulala_cli runs the export command on "requests.http"
    Then the collection variables include base_url with the value "https://dev.example.com"
    And the collection variables include token with the value "abc"

  # Behaviour: CLI-47
  Scenario: Comment lines above a request become the description of the exported request
    Given "requests.http" has the comment "# Lists all users" above the request "Get users"
    When kulala_cli runs the export command on "requests.http"
    Then the description of the exported request contains "Lists all users"

  # Behaviour: CLI-48
  Scenario: Pre-request and post-request scripts are exported as prerequest and test events
    Given "requests.http" holds a request with a pre-request script and a post-request script
    When kulala_cli runs the export command on "requests.http"
    Then the item has a prerequest event that holds the pre-request script
    And the item has a test event that holds the post-request script

  # Behaviour: CLI-49
  Scenario: A file with no requests is left out of the exported collection
    Given the folder "api" holds "notes.http" with only comments and "requests.http" with one request
    When kulala_cli runs the export command on the folder "api"
    Then the collection has a group for "requests.http"
    And the collection has no group for "notes.http"

  # Behaviour: CLI-52
  Scenario Outline: The Lua import and export functions give the same results as the commands
    Given "requests.http" holds one request and "collection.json" is a Postman collection
    When the Lua <function> function is called with "<input>"
    Then <result>
    Examples:
      | function | input | result |
      | export | requests.http | requests.json is written beside the file |
      | import | collection.json | the collection is converted into HTTP request text |
