Feature: Health check and setup messages
  Covers the health report and the messages shown when setup, the HTTP parser or highlighting is missing.
  Each scenario runs one check or load and states what the user reads.

  # Behaviour: EDITOR-116
  Scenario: Health report lists the operating system, Neovim and Kulala versions
    Given kulala.nvim is installed
    When the user runs the health check
    Then the report lists the operating system, the Neovim version and the Kulala version

  # Behaviour: EDITOR-117
  Scenario: Health report lists each tool with its version or as not found
    Given curl is installed and grpcurl is not installed
    When the user runs the health check
    Then the report lists curl with its version
    And the report lists grpcurl as not found

  # Behaviour: EDITOR-118
  Scenario: Health report warns about content types that have no formatter
    Given a content type is configured without a formatter
    When the user runs the health check
    Then the report warns that the content type has no formatter

  # Behaviour: EDITOR-119
  # Exemption(e2e): The parser install fetches its source over the network, a boundary the offline pinned runner lacks, so the install failure this scenario needs cannot be produced there; alternative-proof: tests/functional/behaviours/editor-health_spec.lua
  @e2e-exempt
  Scenario: An http parser that cannot be installed shows an error
    Given the kulala_http parser is not installed and cannot be installed
    When kulala is set up
    Then an error says the kulala_http parser could not be installed

  # Behaviour: EDITOR-120
  Scenario: Missing nvim-treesitter shows a warning about HTTP highlighting
    Given nvim-treesitter is not installed
    When the user opens an http buffer
    Then a warning says nvim-treesitter is needed for HTTP highlighting

  # Behaviour: EDITOR-85
  # Exemption(integration): the guard returns before any file, process, socket or buffer is reached; alternative-proof: tests/unit/behaviours/editor-health_spec.lua
  @integration-exempt
  Scenario: Running a request before setup shows Kulala setup is not initialized
    Given the Kulala setup function has not been called
    When the user runs a request
    Then the error "Kulala setup is not initialized. Check the config." appears

  # Behaviour: EDITOR-86
  Scenario: A window or buffer option that fails is named in an error
    Given a buffer or window option in the Kulala configuration is invalid
    When the result window opens
    Then an error names the option that failed
