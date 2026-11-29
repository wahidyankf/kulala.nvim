Feature: Clearing script globals, cached files and response history
  Covers the commands that clear what Kulala keeps between requests: script globals, cached files and responses.
  Each scenario names one clearing action and what remains afterwards.

  # Behaviour: EDITOR-17
  Scenario Outline: Clearing globals removes the named globals or all of them
    Given the script globals token, user and count are set
    When the user clears <target> from the script globals
    Then <remaining>

    Examples:
      | target | remaining |
      | token | user and count remain |
      | token and user | count remains |
      | all | no script globals remain |

  # Behaviour: EDITOR-18
  Scenario: Clearing cached files deletes saved responses, request data and scripts
    Given a run has saved a response, request data and a script output file
    When the user clears the cached files
    Then none of the saved responses, request data or scripts remain

  # Behaviour: EDITOR-47
  Scenario: Clearing the response history leaves no stored responses
    Given the result window holds a history of three responses
    When the user presses X in the result window
    Then the response history is empty
