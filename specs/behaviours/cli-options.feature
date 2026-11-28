Feature: Kulala CLI options and defaults
  Describes what each option of the kulala_cli command changes in the run and in its output.
  Each scenario gives the command one option or none and checks the visible result.

  # Behaviour: CLI-07
  Scenario: The environment option selects the variables of the named environment
    Given "cli.http" sends a GET request to "https://{{host}}/status"
    And the environment "dev" sets host to "dev.example.com" and the environment "prod" sets host to "prod.example.com"
    When kulala_cli runs "cli.http" with the environment option "prod"
    Then the request is sent to "https://prod.example.com/status"

  # Behaviour: CLI-08
  Scenario: The view option shows the chosen part of each response
    Given "cli.http" holds one POST request whose response has the header "X-Trace: 42" and the body "ok"
    When kulala_cli runs "cli.http" with the view option "headers"
    Then the output shows the response headers
    And the output does not show the response body

  # Behaviour: CLI-09
  Scenario: The report view prints one request table and one summary after the last request
    Given "cli.http" holds three requests
    When kulala_cli runs "cli.http" with the view option "report"
    Then one table of the three requests and one summary are printed
    And they are printed after the result of the third request

  # Behaviour: CLI-10
  Scenario: A name=value option replaces that variable and a pair without a value is ignored
    Given "cli.http" sends a GET request to "https://{{host}}/status" and no environment sets host
    When kulala_cli runs "cli.http" with the substitute options "host=localhost:8080" and "token"
    Then the request is sent to "https://localhost:8080/status"
    And the pair "token" with no value changes nothing

  # Behaviour: CLI-11
  Scenario: Prompt and secret variables are not asked for and take values from options or environment
    Given "cli.http" declares a prompt variable "user" and a secret variable "token" used in a request header
    And the environment "dev" holds the value of the prompt variable "user"
    When kulala_cli runs "cli.http" with the substitute option "token=s3cret"
    Then no prompt is shown
    And the request is sent with both values

  # Behaviour: CLI-12
  Scenario: The halt option stops the run after the first failed request
    Given "cli.http" holds three requests and the second request fails
    When kulala_cli runs "cli.http" with the halt option
    Then the first and second requests are sent
    And the third request is not sent

  # Behaviour: CLI-13
  Scenario: The mono option prints output without colour codes
    Given "cli.http" holds one request
    When kulala_cli runs "cli.http" with the mono option
    Then the output contains no colour escape codes

  # Behaviour: CLI-14
  Scenario: Without the mono option headers and results use the colours of the theme
    Given "cli.http" holds one request
    When kulala_cli runs "cli.http" without the mono option
    Then the header lines and the status line use the highlight colours of the theme

  # Behaviour: CLI-17
  Scenario: Each finished response prints a star and the run prints dots while it waits
    Given "cli.http" holds two requests and the first request answers after one second
    When kulala_cli runs "cli.http"
    Then the output shows dots while the first request waits
    And the output shows one star for each finished response

  # Behaviour: CLI-18
  Scenario: The help option prints the usage text and exits with status 0
    When kulala_cli runs with the help option
    Then the usage text is printed
    And the exit status is 0

  # Behaviour: CLI-19
  Scenario: A bad option value prints the usage to the error output and exits with status 1
    When kulala_cli runs "cli.http" with the view option "fancy"
    Then the usage text is printed to the error output
    And the error output names the view option and lists its choices
    And the exit status is 1

  # Behaviour: CLI-27
  Scenario Outline: Without options the run uses the default for each setting
    Given "cli.http" holds one request
    When kulala_cli runs "cli.http" with no options
    Then the run uses <default> for <setting>
    Examples:
      | setting | default |
      | environment | dev |
      | halt on error | off |
      | response view | body |
