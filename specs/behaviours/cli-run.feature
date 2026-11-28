Feature: Kulala CLI request selection
  Describes which requests the kulala_cli command sends for one file, a folder, several files or a filter.
  Each scenario names the files given to the command and checks which requests are sent or listed.

  # Behaviour: CLI-01
  Scenario: Every request in a file is sent and the output ends with a status line
    Given a file "cli.http" holds the requests "Get", "Create" and "Delete"
    When kulala_cli runs "cli.http"
    Then all three requests are sent
    And the output ends with a status line that reads "Status: OK" or "Status: FAIL"

  # Behaviour: CLI-02
  Scenario: A folder run sends top-level .http files and skips .rest files and subfolders
    Given a folder "api" holds "a.http", "b.http" and "c.rest", each with one request
    And the folder "api" holds a subfolder "nested" with "d.http" that has one request
    When kulala_cli runs the folder "api"
    Then the requests of "a.http" and "b.http" are sent
    And the requests of "c.rest" and "nested/d.http" are not sent

  # Behaviour: CLI-03
  Scenario: Several files given in one call run one after another in the order given
    Given "first.http" and "second.http" each hold one request
    When kulala_cli runs "second.http" and then "first.http"
    Then the request of "second.http" is sent before the request of "first.http"

  # Behaviour: CLI-04
  Scenario: The name filter sends only the requests whose name matches exactly
    Given "cli.http" holds the requests "Login" and "Login Refresh"
    When kulala_cli runs "cli.http" with the name filter "Login"
    Then only the request "Login" is sent

  # Behaviour: CLI-05
  Scenario: The line filter sends only the request shown at that Line in the list
    Given "cli.http" holds the request "Get" shown at Line 3 and the request "Post" shown at Line 9
    When kulala_cli runs "cli.http" with the line filter 9
    Then only the request "Post" is sent

  # Behaviour: CLI-06
  Scenario: The list option prints a Line, Name and URL table per file and sends nothing
    Given "cli.http" holds the requests "Get" and "Post"
    When kulala_cli runs "cli.http" with the list option
    Then the output shows "File:" followed by the path of "cli.http"
    And the output shows a table with the columns Line, Name and URL and one row per request
    And no request is sent

  # Behaviour: CLI-25
  Scenario: Requests without a URL, such as variable-only blocks, are not sent
    Given "cli.http" holds a block that sets only variables and a GET request to the server
    When kulala_cli runs "cli.http"
    Then only the GET request is sent

  # Behaviour: CLI-26
  Scenario: A request that never gets a reply is not counted as a failure
    Given "cli.http" holds one GET request to a server that never sends a reply
    When kulala_cli runs "cli.http"
    Then the run stops waiting after 10 seconds for each request
    And the output ends with the status line "Status: OK"
