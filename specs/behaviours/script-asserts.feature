Feature: Assertions and test suites in scripts
  Assert helpers record a pass or a fail for each check in the run report.
  Each helper checks one kind of value, and a failure shows what was expected and what was found.

  # Behaviour: SCRIPT-38
  Scenario: client.test groups its asserts under a suite heading in the report
    Given a post-request JavaScript script that calls client.test with the heading "Login checks"
    And that suite holds one assert that the response code is 200
    When the request is sent
    Then the report shows a "Login checks" heading with that assert under it

  # Behaviour: SCRIPT-39
  Scenario: A JavaScript assert passes for any truthy value
    Given a JavaScript post-request script that calls assert with the non-empty text "text"
    When the request is sent
    Then the report shows the assert as passed

  # Behaviour: SCRIPT-40
  Scenario Outline: A Lua assert passes only when its value is exactly true
    Given a Lua post-request script that calls assert with <value>
    When the request is sent
    Then the report shows the assert as <result>

    Examples:
      | value | result |
      | true | passed |
      | 1 | failed |
      | "yes" | failed |

  # Behaviour: SCRIPT-41
  Scenario: assert.same passes when the two values are equal and shows its message
    Given a JavaScript post-request script that calls assert.same with the values 2 and 1 + 1 and the message "sum"
    When the request is sent
    Then the report shows the assert as passed with the message "sum"

  # Behaviour: SCRIPT-42
  Scenario Outline: assert.true and assert.false need an exact boolean
    Given a JavaScript post-request script that calls <call>
    When the request is sent
    Then the report shows the assert as <result>

    Examples:
      | call | result |
      | assert.true(true) | passed |
      | assert.true(1) | failed |
      | assert.false(false) | passed |
      | assert.false(0) | failed |

  # Behaviour: SCRIPT-43
  Scenario Outline: assert.hasString checks that the text contains the substring
    Given a post-request script that calls assert.hasString with the text "hello world" and the substring <substring>
    When the request is sent
    Then the report shows the assert as <result>

    Examples:
      | substring | result |
      | "world" | passed |
      | "earth" | failed |

  # Behaviour: SCRIPT-44
  Scenario Outline: assert.responseHas checks one response field such as responseCode
    Given the server answers with status 200
    When a post-request script calls assert.responseHas with responseCode and <expected>
    Then the report shows the assert as <result>

    Examples:
      | expected | result |
      | 200 | passed |
      | 404 | failed |

  # Behaviour: SCRIPT-45
  Scenario Outline: assert.headersHas checks one response header value
    Given the server answers with the header "Content-Type: application/json"
    When a post-request script calls assert.headersHas with "Content-Type" and <expected>
    Then the report shows the assert as <result>

    Examples:
      | expected | result |
      | "application/json" | passed |
      | "text/html" | failed |

  # Behaviour: SCRIPT-46
  Scenario Outline: assert.bodyHas checks that the body contains a text
    Given the server answers with the body "Welcome, Ada"
    When a post-request script calls assert.bodyHas with <text>
    Then the report shows the assert as <result>

    Examples:
      | text | result |
      | "Ada" | passed |
      | "Grace" | failed |

  # Behaviour: SCRIPT-47
  Scenario Outline: assert.jsonHas checks a nested JSON key such as data.name
    Given the server answers with the JSON body {"data":{"name":"Ada"}}
    When a post-request script calls assert.jsonHas with <key> and the expected value Ada
    Then the report shows the assert as <result>

    Examples:
      | key | result |
      | "data.name" | passed |
      | "data.age" | failed |

  # Behaviour: SCRIPT-48
  Scenario: A failed assert shows its expected and actual values
    Given a post-request JavaScript script that calls assert.same with 200 and 404
    When the request is sent
    Then the report shows 200 and 404 as the expected and actual values

  # Behaviour: SCRIPT-49
  Scenario: A failed assert marks its request failed and halts the run
    Given a file with two requests, where the post-request script of the first request has a failing assert
    When the requests are run
    Then the first request is marked failed
    And the second request is not sent

  # Behaviour: SCRIPT-50
  Scenario: Lua assert messages always show the expected and got values
    Given a Lua post-request script that calls assert.same with 2, 3 and the message "sum"
    When the request is sent
    Then the failure message shows the expected value, the got value and "sum"

  # Behaviour: SCRIPT-51
  Scenario: A long value in an assert message is shown whole in the failure message
    Given a JavaScript post-request script that calls assert.same with a 120-character text as the actual value
    When the request is sent
    Then the failure message shows the whole 120-character text

  # Behaviour: SCRIPT-52
  Scenario: An exception inside a client.test block is printed and the next suite still runs
    Given a JavaScript post-request script with a client.test block that throws "boom"
    And a second client.test block after it that passes
    When the request is sent
    Then the exception text "boom" is printed
    And the second client.test block still runs and is reported as passed
