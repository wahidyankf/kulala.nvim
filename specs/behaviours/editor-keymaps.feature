Feature: Keymaps and where they apply
  Covers which keys are mapped, when global keys are enabled, and which buffers and windows the keys apply to.
  Each scenario names one keymap rule and the key behaviour it gives the user.

  # Behaviour: EDITOR-16
  # Exemption(e2e): The n and p keys move the cursor between request lines in a Neovim buffer, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-keymaps_spec.lua
  @e2e-exempt
  Scenario Outline: The n and p keys jump between requests in an http buffer
    Given the cursor is on request two of three in an http buffer
    When the user presses <key>
    Then the cursor is on request <target>

    Examples:
      | key | target |
      | n | three |
      | p | one |

  # Behaviour: EDITOR-36
  Scenario: The j key opens the cookies jar for editing
    Given a cookies jar file exists
    When the user presses j in an http buffer
    Then the cookies jar file opens in a buffer for editing

  # Behaviour: EDITOR-37
  # Exemption(e2e): Whether the global send key is mapped under the leader R prefix is Neovim keymap state read back in one session, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-keymaps_spec.lua
  @e2e-exempt
  Scenario Outline: Global keys are mapped only when global_keymaps is on
    Given the global_keymaps option is <setting>
    When the user checks the global send key under the leader R prefix
    Then the key is <state>

    Examples:
      | setting | state |
      | left at its default | not mapped |
      | set to true | mapped |

  # Behaviour: EDITOR-38
  # Exemption(e2e): The global send key sits under the prefix that global_keymaps_prefix sets, which is Neovim keymap state, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-keymaps_spec.lua
  @e2e-exempt
  Scenario Outline: Global keys sit under leader R unless global_keymaps_prefix changes it
    Given global_keymaps is set to true
    And global_keymaps_prefix is <prefix>
    When the user checks the global send key
    Then the global send key is mapped under <mapped_under>

    Examples:
      | prefix | mapped_under |
      | left at its default | leader R |
      | set to kx | the prefix kx |

  # Behaviour: EDITOR-39
  # Exemption(e2e): The i key opens an inspect float and sends nothing, and the filetype rule is Neovim keymap state, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-keymaps_spec.lua
  @e2e-exempt
  Scenario Outline: Keys with a filetype work only in http and rest buffers
    Given a buffer with filetype <filetype> holds a GET request to a local test server
    When the user presses i in the buffer
    Then <outcome>

    Examples:
      | filetype | outcome |
      | http | the parsed request shows in a floating window |
      | rest | the parsed request shows in a floating window |
      | json | no floating window opens |

  # Behaviour: EDITOR-40
  # Exemption(e2e): Custom global keys that add to, replace or disable defaults are Neovim keymap state, so no process or network boundary lies past the binding; alternative-proof: tests/functional/behaviours/editor-keymaps_spec.lua
  @e2e-exempt
  Scenario Outline: Custom global keys add to, replace or disable the default keys
    Given a custom global key setting that <change>
    When the user checks the default send key
    Then the default send key is <default_state>
    And the custom send key is <custom_state>

    Examples:
      | change | default_state | custom_state |
      | adds a second key for send | still mapped | mapped |
      | replaces the default send key | not mapped | mapped |
      | disables the default send key | not mapped | not mapped |

  # Behaviour: EDITOR-41
  Scenario: Result window keys do nothing in an http buffer
    Given the result window is open in a split next to an http buffer
    And the cursor is in the http buffer
    When the user presses H in the http buffer
    Then the result window pane does not change

  # Behaviour: EDITOR-42
  Scenario: Turning off kulala_keymaps removes the result window keys
    Given kulala_keymaps is set to false
    And the result window is open
    When the user presses H in the result window
    Then the result window pane does not change

  # Behaviour: EDITOR-43
  Scenario: kulala_keymaps_prefix puts a prefix before the result window keys
    Given kulala_keymaps_prefix is set to kx
    And the result window is open
    When the user presses kx and then H in the result window
    Then the result window shows the headers pane

  # Behaviour: EDITOR-56
  # Exemption(e2e): The K hover key is mapped only when the in-process language server is attached to the buffer, so no process, file or network boundary lies past the integration binding; alternative-proof: tests/functional/behaviours/editor-keymaps_spec.lua
  @e2e-exempt
  Scenario Outline: lsp.keymaps decides whether the K hover key is mapped
    Given lsp.keymaps is <setting>
    When the user looks up the K key in an http buffer with the language server attached
    Then the K key is <state>

    Examples:
      | setting | state |
      | left at its default | mapped by Neovim's default LSP keymaps |
      | set to true | mapped |
