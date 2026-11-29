Feature: Kulala CLI import of Postman, OpenAPI and Bruno collections
  Describes the import command, which converts another collection format into HTTP request text.
  Each scenario gives the import command one input and checks how the input is read and reported.

  # Behaviour: CLI-28
  Scenario: The import command converts a collection named with the from option
    Given "collection.json" is a Postman collection with one request named "Get users"
    When kulala_cli runs the import command on "collection.json" with the from option "postman"
    Then the collection is converted into HTTP request text

  # Behaviour: CLI-29
  Scenario: Without the from option a JSON input is read as a Postman collection
    Given "collection.json" is a Postman collection with one request named "Get users"
    When kulala_cli runs the import command on "collection.json" with no from option
    Then the input is converted as a Postman collection

  # Behaviour: CLI-30
  Scenario: A yaml or yml input is always read as OpenAPI whatever the from option says
    Given "api.yaml" is an OpenAPI document
    When kulala_cli runs the import command on "api.yaml" with the from option "postman"
    Then the input is converted as an OpenAPI document

  # Behaviour: CLI-31
  Scenario: A bruno input imports its folder as a Bruno collection
    Given the folder "shop.bruno" holds a Bruno collection with one request
    When kulala_cli runs the import command on "shop.bruno"
    Then the whole folder is converted as a Bruno collection

  # Behaviour: CLI-32
  Scenario: A successful import prints the converter summary
    Given "collection.json" is a Postman collection
    When kulala_cli runs the import command on "collection.json"
    Then the output shows the converter summary, such as "Converted PostMan Collection"

  # Behaviour: CLI-33
  Scenario: A converter failure prints a Formatter error with the converter error text
    Given "broken.json" is not a valid collection
    When kulala_cli runs the import command on "broken.json"
    Then the output shows "Formatter error:" followed by the error text of the converter
