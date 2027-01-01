Feature: HTTP redirect of responses
  How a >> line saves a response body to a file, and when an existing file is overwritten.
  Each scenario sends a request with a redirect line and checks the file that is left on disk.

  # Behaviour: HTTP-82
  Scenario Outline: A redirect line saves the response body to the file it names
    Given a GET request to https://api.example.com/status with the redirect line "<redirect>"
    And the file out.json <existing>
    When the request is sent
    Then <outcome>
    Examples:
      | redirect | existing | outcome |
      | >> ./out.json | does not exist | out.json holds the response body |
      | >>! ./out.json | holds the text old | out.json holds the response body and no old text |

  # Behaviour: HTTP-83
  Scenario: An existing file without the overwrite redirect is kept and warned about
    Given the file out.json holds the text old
    And a GET request to https://api.example.com/status with the redirect line ">> ./out.json"
    When the request is sent
    Then out.json still holds the text old
    And a warning is shown

  # Behaviour: HTTP-100
  Scenario: A function formatter for JSON leaves the redirected response body unformatted
    Given the formatter for application/json is a Lua function
    And a GET request to https://api.example.com/status with the redirect line ">> ./out.json"
    When the request is sent
    Then out.json holds the response body as the server sent it
