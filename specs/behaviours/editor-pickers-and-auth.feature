Feature: Request, environment and auth pickers
  Covers the pickers that find requests, lay out environments, and manage auth configurations.
  Each scenario names one picker key or action and what the user sees next.

  # Behaviour: EDITOR-15
  # Exemption(e2e): The f key opens the request picker, which needs Telescope or Snacks, and the pinned toolset installs neither plugin, so the jump cannot run end to end; alternative-proof: tests/functional/behaviours/editor-pickers-and-auth_spec.lua
  @e2e-exempt
  Scenario: The f key picker jumps to the request the user picks
    Given an http buffer holds requests named login and list
    When the user presses f and picks the request named list
    Then the cursor moves to the line where the list request starts

  # Behaviour: EDITOR-88
  # Exemption(e2e): The pickers.snacks.layout option shapes the Snacks picker, and the pinned toolset does not install Snacks, so the environment picker cannot open; alternative-proof: tests/functional/behaviours/editor-pickers-and-auth_spec.lua
  @e2e-exempt
  Scenario: pickers.snacks.layout sets the layout of the environment picker
    Given pickers.snacks.layout is set to ivy
    And the snacks picker is installed
    When the user opens the environment picker
    Then the picker uses the ivy layout

  # Behaviour: EDITOR-89
  # Exemption(e2e): The request picker keys run one or all requests, and that picker needs Telescope or Snacks, which the pinned toolset does not install; alternative-proof: tests/functional/behaviours/editor-pickers-and-auth_spec.lua
  @e2e-exempt
  Scenario Outline: Request picker keys run the picked request or every request
    Given an http buffer holds requests named login and list
    And the request picker is open with list selected
    When the user presses <key> in the picker
    Then <outcome>

    Examples:
      | key | outcome |
      | r | only the request named list is sent |
      | a | every request in the buffer is sent |

  # Behaviour: EDITOR-90
  Scenario: Request picker warns when the buffer has no readable requests
    Given an http buffer that holds no readable requests
    When the user opens the request picker
    Then the warning "No requests found in the document" appears
    And no picker opens

  # Behaviour: EDITOR-91
  # Exemption(e2e): The auth manager keys act on the chosen configuration inside a Telescope or Snacks picker, and the pinned toolset installs neither plugin; alternative-proof: tests/functional/behaviours/editor-pickers-and-auth_spec.lua
  @e2e-exempt
  Scenario Outline: Auth manager keys act on the chosen auth configuration
    Given the auth manager lists the auth configuration api
    When the user presses <key> on the api configuration
    Then <outcome>

    Examples:
      | key | outcome |
      | a | the user is asked for the name of a new auth configuration |
      | e | the environment file opens for editing |
      | p | the private environment file opens for editing |
      | m | the api configuration is removed |
      | g | a new token is requested for api |
      | f | the token for api is refreshed |
      | r | the token for api is revoked |

  # Behaviour: EDITOR-92
  # Exemption(e2e): Adding or removing an auth configuration is reached from the auth manager picker, which needs Telescope or Snacks, and the pinned toolset has neither; alternative-proof: tests/functional/behaviours/editor-pickers-and-auth_spec.lua
  @e2e-exempt
  Scenario Outline: Adding or removing an auth configuration shows an info message
    Given the auth manager is open
    When the user <action>
    Then the info message "<message>" appears

    Examples:
      | action | message |
      | adds an auth configuration named api | Added new Auth config: api |
      | removes the auth configuration named api | Removed Auth config: api |

  # Behaviour: EDITOR-93
  Scenario: Auth manager warns when neither Telescope nor Snacks is installed
    Given neither Telescope nor Snacks is installed
    When the user opens the auth manager
    Then the warning "Telescope or Snacks is required for auth token management" appears

  # Behaviour: EDITOR-94
  # Exemption(e2e): Signing in opens the authorize page of a third-party OAuth site in a browser window, which the offline end-to-end level can neither reach nor open; alternative-proof: tests/functional/behaviours/editor-pickers-and-auth_spec.lua
  @e2e-exempt
  Scenario: Sign-in opens the authorize page in a window and the redirect page tells the user to close the browser
    Given an OAuth2 auth configuration named api that needs the user to sign in
    When the user signs in with the api configuration
    Then a browser window opens the authorize page
    And the redirect page tells the user to close the browser
