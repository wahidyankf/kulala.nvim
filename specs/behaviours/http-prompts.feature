Feature: HTTP prompts
  How a request asks the user for a value before it is sent.
  Each scenario answers, cancels or hides a prompt and checks what the server receives.

  # Behaviour: HTTP-39
  Scenario: A prompt tag asks for a value before the request is sent
    Given a POST request with the tag "# @prompt userName", the header "Content-Type: text/plain" and the body "{{userName}}"
    When the request is sent and the user answers ada
    Then the user is asked for userName before the request is sent
    And the server receives the body ada

  # Behaviour: HTTP-40
  Scenario: A secret tag asks for a value with hidden input
    Given a request with the tag "# @secret apiKey"
    When the request is sent
    Then the user is asked for apiKey and the typed text is hidden

  # Behaviour: HTTP-41
  Scenario: A cancelled prompt skips that request and the later requests
    Given a file with three requests in order and the second request has the tag "# @prompt token"
    When the file is run and the user cancels the prompt
    Then the first request is sent and the second and third requests are not sent
