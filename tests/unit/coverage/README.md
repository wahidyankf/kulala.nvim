# Coverage Specs

Plain unit specs that raise the line coverage of `lua/` at the unit level (see [the unit README](../README.md)). Each
file names the module it covers, and exercises its public functions through doubles from `tests/unit/behaviours`. A
spec here asserts observable outcomes only: return values, the state it changes, and the calls it makes on a double.

Run one file with `bash scripts/unit.sh tests/unit/coverage/<file>`.
