Feature: Scratchpad and cURL copy and paste
  Covers the scratchpad and the commands that copy a request as cURL or paste a cURL command into an http buffer.
  Each scenario names one command and what it leaves in the buffer or the clipboard.

  # Behaviour: EDITOR-09
  # Exemption(e2e): The b key opens a new unsaved http buffer filled with Lua default text, so no file, process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-curl-and-scratch_spec.lua
  @e2e-exempt
  Scenario: The b key opens a scratchpad filled with the default contents
    Given no scratchpad option has been changed
    When the user presses b
    Then a new unsaved http buffer opens filled with the default scratchpad contents

  # Behaviour: EDITOR-79
  # Exemption(e2e): The scratchpad_default_contents setting fills a new unsaved buffer with Lua text, so no file, process or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-curl-and-scratch_spec.lua
  @e2e-exempt
  Scenario: scratchpad_default_contents sets the text of a new scratchpad
    Given scratchpad_default_contents is set to the line GET https://example.test/status
    When the user presses b
    Then the new scratchpad holds the line GET https://example.test/status

  # Behaviour: EDITOR-10
  Scenario: The c key copies the request under the cursor as a cURL command
    Given the cursor is on a POST request to https://example.test/items with the header X-Trace set to abc
    And the request has a JSON body
    When the user presses c
    Then the clipboard holds a cURL command with the POST method, the URL, the X-Trace header and the body

  # Behaviour: EDITOR-70
  Scenario: Copy as cURL includes a body that is within max_request_size
    Given max_request_size is 1024
    And the request has a body of 16 bytes
    When the user copies the request as cURL
    Then the cURL command contains the body

  # Behaviour: EDITOR-11
  Scenario: The C key pastes a cURL command from the clipboard as a request
    Given the clipboard holds the command curl -X POST https://example.test/items -H "X-Trace: abc"
    When the user presses C in an http buffer
    Then the buffer gets a request line for POST https://example.test/items
    And the buffer gets the header X-Trace with the value abc

  # Behaviour: EDITOR-12
  Scenario: Clipboard text that is not a cURL command shows a parse error
    Given the clipboard holds the text hello world
    When the user pastes from curl in an http buffer
    Then the error "Failed to parse curl command" appears
    And the buffer is unchanged

  # Behaviour: EDITOR-87
  Scenario: Copy with no request under the cursor shows No request found
    Given the cursor is on a blank line of an http buffer
    When the user copies the request as cURL
    Then the error "No request found" appears
    And the clipboard is unchanged
