Feature: Script execution order and runtimes
  Scripts in a request file run before or after the request, in the order they are written.
  The language comes from a first line or a file extension, and Node is set up for JavaScript scripts.

  # Behaviour: SCRIPT-01
  Scenario: Pre-request scripts run before the request and post-request scripts after it
    Given a request with a pre-request script that prints "before" and a post-request script that prints "after"
    When the request is sent
    Then "before" is printed before the request is sent
    And "after" is printed after the response arrives

  # Behaviour: SCRIPT-02
  Scenario Outline: An inline script runs as Lua after a first line of -- lua and as JavaScript otherwise
    Given an inline script with <opening> and the code <code>
    When the request is sent
    Then the script output shows <shown>

    Examples:
      | opening | code | shown |
      | a first line of -- lua | client.log(("ab"):upper()) | AB |
      | no first line of -- lua | client.log("ab".toUpperCase()) | AB |

  # Behaviour: SCRIPT-03
  Scenario Outline: A script file runs as Lua when it ends in .lua and as JavaScript otherwise
    Given a script file named <file> that contains <code>
    When a request that loads the script file is sent
    Then the script output shows <shown>

    Examples:
      | file | code | shown |
      | helper.lua | client.log(("ab"):upper()) | AB |
      | helper.js | client.log("ab".toUpperCase()) | AB |

  # Behaviour: SCRIPT-04
  Scenario: Inline and file scripts of one phase run in the order they are written
    Given a pre-request section with an inline script that prints "first"
    And a script file that prints "second"
    And an inline script that prints "third"
    When the request is sent
    Then the script output lists "first", "second" and "third" in that order

  # Behaviour: SCRIPT-05
  Scenario: A JavaScript script loads a package from the nearest node_modules folder above it
    Given a package "greet" installed in a node_modules folder above the request file
    And no node_modules folder next to the request file
    When a JavaScript pre-request script requires "greet" and prints the greeting it returns
    Then the greeting is printed without any path setup

  # Behaviour: SCRIPT-06
  Scenario: The node_path_resolver setting picks the module folder for JavaScript scripts
    Given the setting scripts.node_path_resolver returns a folder that holds a package "greet"
    When a JavaScript pre-request script requires "greet" and prints the greeting it returns
    Then the greeting is printed

  # Behaviour: SCRIPT-07
  Scenario: JavaScript scripts stop with an install error when node or pnpm is missing
    Given node or pnpm cannot be found on the PATH
    When a request with a JavaScript pre-request script is sent
    Then an install error notice is shown
    And the JavaScript script prints nothing

  # Behaviour: SCRIPT-08
  # Exemption(e2e): The first JavaScript run installs and builds its support package from the public npm registry, a network boundary that the offline pinned runner does not provide; alternative-proof: tests/functional/behaviours/script-execution_spec.lua
  @e2e-exempt
  Scenario: The first JavaScript run installs and builds its support package with progress shown
    Given the JavaScript support package has never been installed on this machine
    When the first request with a JavaScript script is sent
    Then progress messages show the install and build steps
    And the script runs after the build finishes
