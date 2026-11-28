#!/usr/bin/env bash
# The unit level (contracts C12 and C15): every spec under tests/unit, run hermetically, with LuaCov line coverage on.
# The stats and the report go to .tests/coverage (ignored by Git). scripts/coverage-floor.sh reads that report.
# Usage: bash scripts/unit.sh
# Exit: the unit run's own status. The report is written even when a test fails, so the evidence is kept.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT" || exit 1
export TMPDIR="${TMPDIR:-/var/tmp}"
# Pinned tools (busted, luacheck, LuaCov's lua) come first on PATH, as scripts/tests.sh does.
export PATH="$ROOT/.tests/tools/bin:$PATH"
# KULALA_COVERAGE turns the instrument on in tests/minit.lua; .luacov reads the root from KULALA_ROOT.
export KULALA_COVERAGE=1 KULALA_ROOT="$ROOT"

COVERAGE="$ROOT/.tests/coverage"
STATS="$COVERAGE/luacov.stats.out"
REPORT="$COVERAGE/luacov.report.out"

[[ -x $ROOT/.tests/tools/lua/bin/lua ]] || {
  echo "unit: the pinned Lua is missing in .tests; run scripts/bootstrap.sh" >&2
  exit 127
}

# Only this run's stats reach the report: LuaCov merges into an existing stats file, so it is removed first.
rm -rf "$COVERAGE"
mkdir -p "$COVERAGE"

bash "$ROOT/scripts/tests.sh" paths tests/unit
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
