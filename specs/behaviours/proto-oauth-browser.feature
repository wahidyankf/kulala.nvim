Feature: Browser sign-in for OAuth
  Describes how the browser opens for sign-in and what the user is asked or told along the way.
  Each scenario states one visible step of the browser sign-in.

  # Behaviour: PROTO-77
  Scenario: The Browser CMD runs with the Auth URL and the Redirect URL
    Given the configuration "auth-id" sets the Browser CMD to "my-browser"
    When a request using the token variable of "auth-id" is sent
    Then the command "my-browser" is run with the Auth URL as its first argument
    And the Redirect URL is its second argument

  # Behaviour: PROTO-78
  Scenario: A browser that cannot be opened logs a failure
    Given the default browser cannot be started
    When a request using the token variable of "auth-id" is sent
    Then the log shows "Failed to open browser"

  # Behaviour: PROTO-79
  Scenario: A Redirect URL that is not localhost asks the user to paste the code
    Given the configuration "auth-id" has the Redirect URL "https://app.example.com/callback" and no Browser CMD
    When the user completes the sign-in in the browser
    Then the user is asked to copy the code from the redirect URL and paste it

  # Behaviour: PROTO-80
  Scenario: A redirect that never arrives gives up after 30 seconds with a timeout error
    Given the configuration "auth-id" has the Redirect URL "http://localhost:1234"
    And the browser never sends the redirect
    When 30 seconds pass after the browser opens
    Then the token acquisition stops with a timeout error

  # Behaviour: PROTO-81
  Scenario: Ctrl-C cancels token acquisition and stops the redirect listener
    Given the request is waiting for the redirect on port 1234 of localhost
    When the user presses Ctrl-C
    Then the token acquisition is cancelled
    And nothing listens on port 1234 of localhost

  # Behaviour: PROTO-82
  Scenario: The access token, refresh token and expiry are saved to the private env file
    Given a sign-in for "auth-id" returns the access token "access-1", the refresh token "refresh-1" and expires_in 3600
    When the token is acquired
    Then http-client.private.env.json holds "access-1" and "refresh-1" under the auth data of "auth-id"
    And the file holds the expiry time of the access token
