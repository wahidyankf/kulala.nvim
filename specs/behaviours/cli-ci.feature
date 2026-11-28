Feature: Kulala CI install script
  Describes the kulala_ci script that prepares a CI runner for the Kulala CLI.
  The scenario checks the banner the script prints and the package it installs.

  # Behaviour: CLI-103
  Scenario: The CI script prints banners and installs jq with apt-get
    Given the kulala_ci script runs on a runner with sudo and apt-get
    When the script runs
    Then the output shows the banners "RUNNING KULALA CI" and "Installing JQ"
    And jq is installed with sudo apt-get
