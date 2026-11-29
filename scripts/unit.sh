#!/usr/bin/env bash
# The unit level (contracts C12 and C15): every spec under tests/unit, run hermetically, with LuaCov line coverage on.
# The stats and the report go to .tests/coverage, or to KULALA_COVERAGE_DIR when it is set (both ignored by Git).
# scripts/coverage-floor.sh reads the default report.
# Usage: bash scripts/unit.sh [relative path ...]
#   The arguments are spec paths relative to the root; the default is tests/unit. The report is written either way.
# Exit: the unit run's own status (124 when KULALA_TEST_TIMEOUT stops it). The report is written even when a test
# fails, so the evidence is kept.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT" || exit 1
export TMPDIR="${TMPDIR:-/var/tmp}"
# Pinned tools (busted, luacheck, LuaCov's lua) come first on PATH, as scripts/tests.sh does.
export PATH="$ROOT/.tests/tools/bin:$PATH"
# KULALA_COVERAGE turns the instrument on in tests/minit.lua; .luacov reads the root from KULALA_ROOT.
export KULALA_COVERAGE=1 KULALA_ROOT="$ROOT"

# KULALA_COVERAGE_DIR: a private directory for this run's stats and report, so parallel runs do not share them.
# A relative value is taken from the root. The resolved path is exported for .luacov.
COVERAGE="${KULALA_COVERAGE_DIR:-$ROOT/.tests/coverage}"
[[ $COVERAGE == /* ]] || COVERAGE="$ROOT/$COVERAGE"
export KULALA_COVERAGE_DIR="$COVERAGE"
STATS="$COVERAGE/luacov.stats.out"
REPORT="$COVERAGE/luacov.report.out"

[[ -x $ROOT/.tests/tools/lua/bin/lua ]] || {
  echo "unit: the pinned Lua is missing in .tests; run scripts/bootstrap.sh" >&2
  exit 127
}

# The spec paths: the arguments, or tests/unit when there are none. Each must exist under the root.
if (($# == 0)); then
  set -- tests/unit
fi
for spec in "$@"; do
  [[ $spec != /* && -e $ROOT/$spec ]] || {
    echo "unit: '$spec' is not an existing path relative to the repository root" >&2
    exit 2
  }
done

# Only this run's stats reach the report: LuaCov merges into an existing stats file, so both files are removed first.
rm -f "$STATS" "$REPORT"
mkdir -p "$COVERAGE"

bash "$ROOT/scripts/tests.sh" paths "$@"
status=$?

if [[ -s $STATS ]]; then
  "$ROOT/.tests/tools/lua/bin/lua" -e \
    "require('luacov.runner').load_config(); require('luacov.reporter').report()" || status=1
fi

if [[ -s $REPORT ]]; then
  echo "unit coverage (LuaCov, unit run only): $(awk '$1 == "Total"' "$REPORT")"
else
  echo "unit coverage: no report was written; the instrument measured nothing" >&2
  [[ $status -ne 0 ]] || status=1
fi
exit "$status"
