Feature: HTTP environments
  How environment files, the selected environment and OS variables supply values to {{NAME}} references.
  Each scenario sets up the environment sources and checks the value that a request sends.

  # Behaviour: HTTP-57
  Scenario: Selected environment values fill variables and shared values apply to all
    Given the $shared section of the env file holds apiVersion as 2
    And the dev environment holds host as dev.example.com
    And a GET request to https://{{host}}/status with the header "X-Api-Version: {{apiVersion}}"
    When the request is sent with the dev environment selected
    Then the server receives a GET request for /status on dev.example.com with X-Api-Version 2

  # Behaviour: HTTP-58
  Scenario Outline: The default env or the -e option picks the environment used
    Given the default_env setting is dev and the env file holds host for dev and host for prod
    And <setup>
    When a GET request to https://{{host}}/status is sent
    Then the server receives a request for /status on <host>
    Examples:
      | setup | host |
      | no -e option is given | dev.example.com |
      | the command is run with -e prod | prod.example.com |

  # Behaviour: HTTP-59
  Scenario: Private env file values override the shared env file
    Given the shared env file holds host as shared.example.com
    And the private env file holds host as private.example.com
    When a GET request to https://{{host}}/status is sent
    Then the server receives a request for /status on private.example.com

  # Behaviour: HTTP-60
  Scenario Outline: Env files merge from parent folders and .env uses only the nearest
    Given the parent folder holds a <kind> that sets apiVersion to 2
    And the request folder holds a <kind> that sets host to dev.example.com
    When a GET request to https://{{host}}/status?v={{apiVersion}} is sent
    Then <outcome>
    Examples:
      | kind | outcome |
      | http-client env JSON file | the server receives /status?v=2 on dev.example.com |
      | .env file | the {{apiVersion}} reference is sent as text |

  # Behaviour: HTTP-61
  Scenario: The http-client env value beats .env, which beats OS environment variables
    Given the http-client env file sets host to client.example.com
    And the .env file sets host to dotenv.example.com
    And the OS environment sets host to os.example.com
    When a GET request to https://{{host}}/status is sent
    Then the server receives a request for /status on client.example.com

  # Behaviour: HTTP-62
  Scenario: An OS environment variable is usable as a NAME reference
    Given the OS environment sets KULALA_TEST_HOST to os.example.com
    And a GET request to https://{{KULALA_TEST_HOST}}/status
    When the request is sent
    Then the server receives a GET request for /status on os.example.com

  # Behaviour: HTTP-66
  Scenario: A missing private env file is created when auth data is stored
    Given no http-client.private.env.json file exists in the workspace
    When auth data is stored
    Then the file http-client.private.env.json is created

  # Behaviour: HTTP-67
  Scenario Outline: environment_scope decides whether variables are shared between buffers
    Given environment_scope is set to <scope>
    And a variable is set to abc in buffer A
    When a request in buffer B uses the variable
    Then the variable <visible> in buffer B
    Examples:
      | scope | visible |
      | b | is not visible |
      | g | is visible with the value abc |
