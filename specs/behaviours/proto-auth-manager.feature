Feature: Authentication Manager keys
  Describes the Authentication Manager picker: how it opens and what each key does to a configuration.
  Each scenario states one key press or keymap and its visible result.

  # Behaviour: PROTO-87
  Scenario Outline: The Ru keymap opens the Authentication Manager in http and rest files
    Given a buffer with the filetype "<filetype>"
    When the user presses the leader key, then R and u
    Then the Authentication Manager opens

    Examples:
      | filetype |
      | http     |
      | rest     |

  # Behaviour: PROTO-88
  Scenario Outline: The a, e, p and m keys add, edit, edit privately and remove a configuration
    Given the Authentication Manager is open with the configuration "auth-id"
    When the user presses "<key>"
    Then <result>

    Examples:
      | key | result                                                             |
      | a   | a configuration template is added to http-client.env.json          |
      | e   | http-client.env.json opens for editing                             |
      | p   | http-client.private.env.json opens for editing                     |
      | m   | the configuration "auth-id" is removed                              |

  # Behaviour: PROTO-89
  Scenario Outline: The g, f and r keys acquire, refresh and revoke an access token
    Given the Authentication Manager is open with the configuration "auth-id" and a saved access token
    When the user presses "<key>"
    Then <result>

    Examples:
      | key | result                                                            |
      | g   | a new access token is acquired for "auth-id"                      |
      | f   | the access token for "auth-id" is refreshed                       |
      | r   | the access token for "auth-id" is revoked and its data is removed |
