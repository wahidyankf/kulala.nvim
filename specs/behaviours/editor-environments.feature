Feature: Choosing request environments
  Covers how the chosen environment is used, how it is picked by name, and the messages shown when none loads.
  Each scenario states the environment a request uses or the message the user reads.

  # Behaviour: EDITOR-20
  Scenario Outline: A request uses the chosen environment or the default when none is chosen
    Given default_env is dev
    And <choice>
    When the user runs a request
    Then the request uses the environment <used>

    Examples:
      | choice | used |
      | the user has selected the environment prod | prod |
      | the user has not selected an environment | dev |

  # Behaviour: EDITOR-21
  Scenario: Selecting an environment by name confirms it in an info message
    Given http-client.env.json defines the environments dev and prod
    When the user selects the environment prod
    Then the info message "Selected environment: prod" appears

  # Behaviour: EDITOR-22
  Scenario: The e key opens an environment picker when no name is given
    Given http-client.env.json defines the environments dev and prod
    When the user presses e in an http buffer
    Then a picker lists the environments dev and prod

  # Behaviour: EDITOR-23
  Scenario: A missing env file prompts before one is created
    Given no http-client.env.json exists in the buffer folder or its parent folders
    When the user selects an environment
    Then the prompt "Create http-client.env.json?" offers the choices Yes and No

  # Behaviour: EDITOR-24
  Scenario: No environment loaded shows the error No environment found
    Given the http-client.env.json file defines no environments
    When the user selects an environment
    Then the error "No environment found" appears
