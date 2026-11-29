Feature: Plugin API, version, import and export
  Covers the Lua API callbacks, the version message, the GraphQL schema download, and import and export of collections.
  Each scenario names one API call or file conversion and what the caller or user receives.

  # Behaviour: EDITOR-19
  Scenario: The g key downloads the GraphQL schema next to the http file
    Given an http buffer holds a GraphQL request to a local test server that serves its schema
    When the user presses g on the GraphQL request
    Then the schema is saved in the same folder as the http file

  # Behaviour: EDITOR-30
  Scenario: after_request callbacks receive the headers, body and response
    Given an after_request callback is registered through the plugin API
    When a request completes with status 200
    Then the callback receives the response headers, the body and the response

  # Behaviour: EDITOR-31
  Scenario: after_next_request callbacks run for one request only
    Given an after_next_request callback is registered through the plugin API
    When two requests run one after another
    Then the callback runs for the first request only

  # Behaviour: EDITOR-32
  # Exemption(integration): no file, process, socket, buffer or window is touched; alternative-proof: tests/unit/behaviours/editor-api-and-import_spec.lua
  @integration-exempt
  Scenario: An unknown event name logs an Invalid event name error
    Given no event named bogus exists in the plugin API
    When a callback is registered for the event bogus
    Then an error "Invalid event name: bogus" is logged

  # Behaviour: EDITOR-33
  # Exemption(integration): no file, process, socket, buffer or window is touched; alternative-proof: tests/unit/behaviours/editor-api-and-import_spec.lua
  @integration-exempt
  Scenario: Version command shows the Kulala and Neovim versions
    Given kulala.nvim is installed
    When the user asks for the version
    Then an info message shows the Kulala version and the Neovim version

  # Behaviour: EDITOR-34
  Scenario Outline: Importing a collection creates http requests
    Given a <format> file with two requests
    When the user imports the file
    Then the imported http buffer holds two requests

    Examples:
      | format |
      | Postman collection |
      | OpenAPI document |
      | Bruno collection |

  # Behaviour: EDITOR-35
  Scenario Outline: Exporting writes every request to a Postman collection
    Given the source is <source>
    And the source holds two requests
    When the user exports the source to a Postman collection
    Then the Postman collection file lists every request in the source

    Examples:
      | source |
      | the current buffer |
      | a file |
      | a folder of http files |
