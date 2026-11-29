Feature: Language server for HTTP files
  Covers when the language server attaches, which editing features it offers, and how it formats requests.
  Each scenario names one LSP setting or feature and what the user sees in an http buffer.

  # Behaviour: EDITOR-113
  # Exemption(e2e): The language server attaches through an in-process server that Neovim starts with vim.lsp.start, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: lsp.filetypes decides which buffers start the language server
    Given lsp.enable is on and lsp.filetypes lists only <configured>
    When the user opens a <opened> buffer
    Then the language server <attached> the buffer

    Examples:
      | configured | opened | attached |
      | http | http | attaches to |
      | http | rest | does not attach to |

  # Behaviour: EDITOR-114
  # Exemption(e2e): Script-block indentation is an lsp.formatter option that the in-process language server applies to buffer text, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-lsp_spec.lua
  @e2e-exempt
  Scenario: lsp.formatter indent sets the indentation of script blocks
    Given the LSP formatter indent is set to 4
    When the language server formats an http buffer with a script block
    Then the script lines are indented by 4 spaces

  # Behaviour: EDITOR-115
  # Exemption(e2e): The on_attach hook runs inside Neovim when the in-process language server attaches to an http buffer, so no process, file or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-lsp_spec.lua
  @e2e-exempt
  Scenario: lsp.on_attach runs the configured function for the attached buffer
    Given lsp.on_attach is a function that records the buffer it receives
    When the language server attaches to an http buffer
    Then the function runs with that http buffer

  # Behaviour: EDITOR-121
  # Exemption(e2e): Attachment to http, rest, json, yaml and bruno buffers is decided by the in-process language server inside Neovim, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: The language server attaches to http, rest, json, yaml and bruno buffers
    Given lsp.enable is on with the default lsp.filetypes
    When the user opens a <filetype> buffer
    Then the language server attaches to the buffer

    Examples:
      | filetype |
      | http |
      | rest |
      | json |
      | yaml |
      | bruno |

  # Behaviour: EDITOR-122
  # Exemption(e2e): Completion, hover, symbols and code actions are answered by the in-process language server at a request line inside Neovim, so no process or network boundary lies past it; alternative-proof: tests/functional/behaviours/editor-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: The language server offers completion, hover, symbols and code actions
    Given the language server is attached to an http buffer
    When the user asks for <feature> at a request line
    Then the server returns <result>

    Examples:
      | feature | result |
      | completion | a list of completion items |
      | hover (K) | hover text for the item under the cursor |
      | symbols | the requests as document symbols |
      | code actions | code actions for the request line |

  # Behaviour: EDITOR-123
  # Exemption(e2e): LSP formatting rewrites the whole buffer or a selected range in the in-process language server, so no process, file or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: LSP formatting rewrites the whole buffer or only the selected range
    Given an http buffer holds a badly indented request
    When the user formats the <scope> with the language server
    Then the lines in the <scope> are reformatted

    Examples:
      | scope |
      | whole buffer |
      | selected range |

  # Behaviour: EDITOR-124
  # Exemption(e2e): Folding a request hides its body lines through folding ranges the in-process language server sets in Neovim, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-lsp_spec.lua
  @e2e-exempt
  Scenario: Folding hides the body lines of a request
    Given an http buffer holds a request with a body of three lines
    When the user folds the request
    Then the body lines are hidden under the request line

  # Behaviour: EDITOR-125
  # Exemption(e2e): The collection conversion reads a Bruno collection that the integration binding already writes to a scratch folder, and the in-process language server adds no boundary; alternative-proof: tests/functional/behaviours/editor-lsp_spec.lua
  @e2e-exempt
  Scenario Outline: A code action converts a collection file into http requests
    Given a <format> file with two requests is open
    When the user applies the code action that converts it
    Then the buffer holds http requests for both

    Examples:
      | format |
      | JSON collection |
      | YAML collection |
      | Bruno collection |
