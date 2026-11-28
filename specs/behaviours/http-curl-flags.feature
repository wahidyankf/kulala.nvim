Feature: HTTP curl flags
  How options and per-request tags pass extra flags to the curl call that sends a request.
  Each scenario checks the effect that a flag has on the request the server receives.

  # Behaviour: HTTP-18
  Scenario: Additional curl options are added to every request
    Given the option additional_curl_options is set to --compressed
    When two requests are sent
    Then both requests carry an Accept-Encoding header

  # Behaviour: HTTP-28
  Scenario: A curl tag adds its flag to the request
    Given a POST request with the tag "# @curl-data-urlencode" whose value is "text=a b"
    When the request is sent
    Then the server receives the body text=a%20b

  # Behaviour: HTTP-29
  Scenario: Deprecated curl-global and grpc-global flags warn and are ignored
    Given a request carries a tag that starts with curl-global-
    When the request is sent
    Then the request is still sent without that flag and a deprecation warning is shown

  # Behaviour: HTTP-30
  Scenario: An accept chunked tag streams the response as chunks arrive
    Given a request tagged "# @accept chunked" to a server that sends its response in timed chunks
    When the request is sent
    Then the first chunk is shown before the last chunk has arrived
