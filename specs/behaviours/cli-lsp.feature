Feature: Kulala language server in http, rest, json, yaml and bruno buffers
  Describes what the Kulala language server offers in the editor: attaching, completion, hover, outline,
  folding, formatting, code actions and errors. Each scenario opens a buffer and checks one editor feature.

  # Behaviour: CLI-50
  # Exemption(e2e): Export file and Export folder code actions come from the in-process language server inside Neovim, so no process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: Export file and export folder actions are offered in http and rest buffers
    Given an open <filetype> buffer with the language server attached
    When the code actions are listed
    Then the code actions include "Export file" and "Export folder"
    Examples:
      | filetype |
      | http |
      | rest |

  # Behaviour: CLI-51
  # Exemption(e2e): The Convert to HTTP code action is offered by the in-process language server for json, yaml and bruno buffers, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: The Convert to HTTP action is offered in json, yaml and bruno buffers
    Given an open <filetype> buffer with the language server attached
    When the code actions are listed
    Then the code actions include "Convert to HTTP"
    Examples:
      | filetype |
      | json |
      | yaml |
      | bruno |

  # Behaviour: CLI-72
  # Exemption(e2e): Attaching the in-process language server to these buffer types is decided inside Neovim, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: The language server attaches to http, rest, json, yaml and bruno buffers
    Given the language server is enabled with its default file types
    When a buffer of type <filetype> is opened
    Then the Kulala language server is attached to the buffer
    Examples:
      | filetype |
      | http |
      | rest |
      | json |
      | yaml |
      | bruno |

  # Behaviour: CLI-73
  # Exemption(e2e): Method and scheme completion is answered by the in-process language server at a cursor position in Neovim, so no process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: Completion offers methods on a new line and the scheme after a method
    Given an open http buffer with the cursor on <position>
    When completion is requested at the cursor
    Then the list offers <offered>
    Examples:
      | position | offered |
      | a blank line | methods such as GET |
      | the end of a line that reads "GET " | the scheme https:// |

  # Behaviour: CLI-74
  # Exemption(e2e): Header name and header value completion is answered by the in-process language server inside Neovim, so no process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: Completion offers header names and then header values after the colon
    Given an open http buffer with a request and the cursor at <position>
    When completion is requested at the cursor
    Then the list offers <offered>
    Examples:
      | position | offered |
      | a new line under a request | the header name Content-Type |
      | the end of a line that reads "Content-Type: " | the value application/json |

  # Behaviour: CLI-75
  # Exemption(e2e): Completion after double braces reads buffer variables, environment and request names held by the in-process language server, so no process or network boundary lies past it; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: Completion after double braces offers document, environment and request names
    Given an open http buffer that sets "@baseUrl" and holds a request named "Login"
    And the environment "dev" sets "token"
    When completion is requested after "{{"
    Then the list offers "baseUrl", "token" and "Login"

  # Behaviour: CLI-76
  # Exemption(e2e): Dynamic variable and auth token snippets are Lua tables the in-process language server returns inside Neovim, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: Completion after {{$ offers dynamic variables and the auth tokens as snippets
    Given an open http buffer
    When completion is requested after "{{$"
    Then the list offers dynamic variables such as "$uuid"
    And the list offers "$auth.token" as a snippet

  # Behaviour: CLI-77
  # Exemption(e2e): Metadata name completion is answered by the in-process language server over buffer text, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: Completion after the metadata marker offers metadata names
    Given an open http buffer with a request
    When completion is requested after "# @"
    Then the list offers metadata names such as "prompt"

  # Behaviour: CLI-78
  # Exemption(e2e): Curl and grpc flag lists are Lua tables that the in-process language server returns, so no grpcurl or curl process is started past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: Completion after @curl- and @grpc- offers the flags of that tool
    Given an open http buffer with a request
    When completion is requested after "<marker>"
    Then the list offers <offers>
    Examples:
      | marker | offers |
      | @curl- | curl flags |
      | @grpc- | grpc flags |

  # Behaviour: CLI-79
  # Exemption(e2e): Script API names are offered by the in-process language server inside a script block or JavaScript buffer, so no process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: Completion inside script blocks and JavaScript buffers offers script API names
    Given <buffer>
    When completion is requested inside the script
    Then the list offers script API names such as "client" and "response"
    Examples:
      | buffer |
      | an http buffer with a script block |
      | a JavaScript buffer |

  # Behaviour: CLI-80
  # Exemption(e2e): Request names after run # come from the buffer that the in-process language server parses, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: Completion after run # offers the request names of the file
    Given an open http buffer that holds the requests "Login" and "Create user"
    When completion is requested after "run #"
    Then the list offers "Login" and "Create user"

  # Behaviour: CLI-81
  # Exemption(e2e): Snippets after angle brackets come from the in-process language server for a script or redirect line in Neovim, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: Completion after angle brackets offers snippets for script and redirect lines
    Given an open http buffer with <line>
    When completion is requested after "<marker>"
    Then the list offers <offers>
    Examples:
      | marker | line | offers |
      | < | a script line | snippets for request scripts |
      | > | a redirect line | snippets for response scripts |

  # Behaviour: CLI-82
  # Exemption(e2e): GraphQL names come from a schema file that the integration binding already writes in a real scratch folder, so the language server adds no process or network boundary; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: Completion of GraphQL names comes from the schema file next to the buffer
    Given a GraphQL request to "https://api.example.com/graphql"
    And the file "api.example.com.graphql-schema.json" next to the buffer
    And that file has the query field "users" with the argument "limit"
    When completion is requested <position>
    Then the list offers <offered>
    Examples:
      | position | offered |
      | inside the query block | users |
      | inside the parentheses after users | limit |

  # Behaviour: CLI-83
  # Exemption(e2e): The missing-schema warning is one check on a file path in the in-process language server, and the integration binding already uses the same real scratch folder; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: A missing GraphQL schema file is reported with a warning only once
    Given a GraphQL request whose schema file is missing next to the buffer
    When completion is requested twice inside the request
    Then the warning "Cannot find" with the schema path is shown once
    And the warning ends with "LSP GraphQL features will not be available."

  # Behaviour: CLI-84
  # Exemption(e2e): Hover shows inspect details that Lua builds from the buffer without sending the request, so no process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: Hover over a request shows the same details as the inspect command
    Given an open http buffer with a request "Get users" to "https://api.example.com/users"
    When hover is requested over the request line
    Then the hover shows the same details the inspect command shows for the request

  # Behaviour: CLI-85
  # Exemption(e2e): The document outline is built by the in-process language server from buffer text, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: The outline lists each request with its metadata, method, URL, headers and body
    Given an open http buffer with a request named "Get users" that has a metadata line, headers and a body
    When the document outline is requested
    Then "Get users" is listed with children for its metadata, method, URL, headers and body

  # Behaviour: CLI-86
  # Exemption(e2e): Folding ranges for request and comment blocks come from the in-process language server over buffer text, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: Folding covers each request block and each comment block
    Given an open http buffer with a comment block and a request block
    When folding ranges are requested
    Then the comment block and the request block are both foldable ranges

  # Behaviour: CLI-87
  # Exemption(e2e): Whole-document or range formatting rewrites buffer lines inside the in-process language server, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: Formatting covers the whole document or a range when the formatter is enabled
    Given the formatter is enabled and an http buffer has two requests with unformatted headers
    When <action>
    Then <result>
    Examples:
      | action | result |
      | the whole document is formatted | both requests have formatted headers |
      | only the lines of the first request are formatted as a range | only the first request has formatted headers |

  # Behaviour: CLI-88
  # Exemption(e2e): The fourteen Kulala code actions are Lua entries the in-process language server lists for http and rest buffers, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: Code actions offer the 14 Kulala commands in http and rest buffers
    Given an open http buffer
    When the code actions are listed
    Then exactly 14 Kulala commands are offered
    And the commands include "Copy as cURL", "Send request" and "Export folder"

  # Behaviour: CLI-89
  # Exemption(e2e): The Errors in Kulala LSP message comes from a failure the in-process language server raises while it handles a request, so no process or network boundary lies past it; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: A language server failure prints Errors in Kulala LSP and offers a bug report
    Given the language server is running
    When the language server fails while it handles a request
    Then the message "Errors in Kulala LSP:" followed by the error is shown
    And the user is asked whether to generate a bug report

  # Behaviour: CLI-90
  # Exemption(e2e): The exit message reports the code the in-process language server returns when it is told to exit, so no separate process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/cli-lsp_spec.lua
  @e2e-exempt
  Scenario: A language server that stops prints its exit code
    Given the language server is running
    When the language server is told to exit
    Then the message "Server exited with code" followed by the exit code is shown
