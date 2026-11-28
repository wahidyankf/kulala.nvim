Feature: Syntax diagnostics and missing file warnings
  Describes the editor diagnostics for request syntax errors and for imports that name a missing file.
  Each scenario edits or opens a buffer and checks the diagnostic shown on its line.

  # Behaviour: CLI-91
  Scenario: A broken request block is marked with a parsing error while the text changes
    Given an open http buffer with a request block that holds a line which is not valid request syntax
    When the text of the buffer changes
    Then an error marker that reads "Parsing error" is shown on the broken lines

  # Behaviour: CLI-92
  Scenario: An import of a missing file shows a warning on the import line
    Given a request block that imports the file "shared.http" and that file does not exist
    When the buffer is checked
    Then a warning reads "The file" followed by the path of "shared.http" and "was not found."
    And the warning is shown on the line of the import
