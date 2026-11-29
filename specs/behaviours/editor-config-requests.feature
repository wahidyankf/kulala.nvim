Feature: Request sending options
  Covers the options that change how requests run: tool paths, timeouts, cookies, variables and hooks.
  Each scenario sets one option and checks what changes in the request or the tool run.

  # Behaviour: EDITOR-95
  Scenario Outline: curl_path and grpcurl_path choose the tool binary that runs requests
    Given <option> points to a custom <tool> binary
    When the user runs a request that uses <tool>
    Then the custom <tool> binary runs the request

    Examples:
      | option | tool |
      | curl_path | curl |
      | grpcurl_path | grpcurl |

  # Behaviour: EDITOR-96
  Scenario: additional_curl_options adds its flags to every curl run
    Given additional_curl_options lists the flag --compressed
    When the user runs two requests
    Then both curl runs include the flag --compressed

  # Behaviour: EDITOR-97
  Scenario Outline: environment_scope and default_env set request variable scope and the default environment
    Given <setting> is set to <value>
    When the user <action>
    Then <outcome>

    Examples:
      | setting | value | action | outcome |
      | environment_scope | b | saves a variable, then reads it in another buffer | the reader sees no value |
      | environment_scope | g | saves a variable, then reads it in another buffer | the reader sees the value |
      | default_env | prod | runs a request with no environment selected | the request uses the prod environment |

  # Behaviour: EDITOR-98
  Scenario: vscode_rest_client_environmentvars reads variables from VS Code settings
    Given vscode_rest_client_environmentvars is on
    And the VS Code settings define the rest-client environment variable host as example.test
    When the user runs a request to https://{{host}}/status
    Then the request is sent to https://example.test/status

  # Behaviour: EDITOR-99
  Scenario Outline: variables_scope decides which requests see a variable set earlier
    Given variables_scope is <scope>
    And the first request in the document sets the variable token to one
    When the second request in the document uses the variable token
    Then the second request sees <seen>

    Examples:
      | scope | seen |
      | document | the value one |
      | request | no value from the first request |

  # Behaviour: EDITOR-100
  Scenario: custom_dynamic_variables adds a dollar variable you define
    Given custom_dynamic_variables defines $myValue that returns the text fixed-value
    When the user runs a request whose body uses {{$myValue}}
    Then the request body sends the text fixed-value in its place

  # Behaviour: EDITOR-101
  Scenario: request_timeout ends a request that runs past the limit
    Given request_timeout is 500 milliseconds
    And a request to a local test server answers after 2000 milliseconds
    When the user runs the request
    Then the request fails with a timeout error

  # Behaviour: EDITOR-102
  Scenario: halt_on_error stops a request sequence at the first failure
    Given halt_on_error is on
    And a sequence of three requests where the second request fails
    When the user runs all requests in the buffer
    Then the third request is not sent

  # Behaviour: EDITOR-103
  Scenario: certificates set the client certificate, key and CA file for a host
    Given certificates lists the host example.test with a client certificate file, a key file and a CA file
    When the user runs a request to https://example.test/secure
    Then the request presents the client certificate and key and trusts the CA file

  # Behaviour: EDITOR-104
  Scenario Outline: urlencode options control how query values are escaped
    Given urlencode is <urlencode>
    And the query value is <value>
    When the user runs a request with that query value
    Then the request URL carries <sent>

    Examples:
      | urlencode | value | sent |
      | always | a b | q=a%20b |
      | skipencoded | a%20b | q=a%20b |

  # Behaviour: EDITOR-105
  Scenario: write_cookies saves response cookies to the cookie jar
    Given write_cookies is on
    When a response sets the cookie session to abc
    Then the cookie jar holds the cookie session with the value abc

  # Behaviour: EDITOR-106
  Scenario: contenttypes sets the formatter used for a content type
    Given contenttypes sets the formatter for application/json to jq
    And jq is installed
    When a response with content type application/json is shown
    Then the body is formatted with jq

  # Behaviour: EDITOR-107
  Scenario: format_json_on_redirect formats JSON written to a file
    Given format_json_on_redirect is on
    When a request writes a JSON response to a file with a redirect
    Then the file holds the JSON with indentation

  # Behaviour: EDITOR-108
  Scenario: before_request can stop a request before it is sent
    Given before_request is a function that returns false for requests to /blocked
    When the user runs a request to /blocked
    Then the request is not sent

  # Behaviour: EDITOR-109
  Scenario: node_path_resolver sets NODE_PATH for JavaScript scripts
    Given node_path_resolver returns /opt/lib/node for the folder of the http file
    When a JavaScript pre-request script reads NODE_PATH
    Then the script reads the value /opt/lib/node

  # Behaviour: EDITOR-110
  # Exemption(integration): the level check only prints a message; no file, process or buffer is reached; alternative-proof: tests/unit/behaviours/editor-config-requests_spec.lua
  @integration-exempt
  Scenario Outline: The debug level decides which notices are shown
    Given debug is set to <level>
    When the plugin writes a debug notice
    Then <shown>

    Examples:
      | level | shown |
      | 0 | no notice is shown |
      | 4 | the debug notice is shown |

  # Behaviour: EDITOR-112
  Scenario Outline: websocat_path and openssl_path choose the tool binaries
    Given <option> points to a custom <tool> binary
    When the user <action>
    Then the custom <tool> binary runs

    Examples:
      | option | tool | action |
      | websocat_path | websocat | opens a WebSocket connection |
      | openssl_path | openssl | signs in with an OAuth2 auth configuration |
