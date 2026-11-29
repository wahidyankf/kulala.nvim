#!/usr/bin/env bash
# The coverage floor (contract C15): reads the summary percent of one LuaCov report and fails below the floor.
# Usage: bash scripts/coverage-floor.sh <report> [floor]
#   The floor defaults to COVERAGE_FLOOR in scripts/coverage.conf.
# Exit: 0 at or above the floor. 1 below it, or when the report is missing, empty or has no summary line, because an
# instrument that measured nothing is not a pass. 2 for a usage error.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONF="$ROOT/scripts/coverage.conf"

usage() {
  echo "usage: coverage-floor.sh <report> [floor]" >&2
  exit 2
}

# conf_value KEY: prints the value of KEY=VALUE in scripts/coverage.conf; fails when the key is absent.
conf_value() {
  local key=$1 line
  [[ -f $CONF ]] || return 1
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line == "$key="* ]]; then
      printf '%s\n' "${line#"$key="}"
      return 0
    fi
  done < "$CONF"
  return 1
}

[[ $# -ge 1 && $# -le 2 ]] || usage
report=$1
floor=${2:-}
if [[ -z $floor ]]; then
  floor="$(conf_value COVERAGE_FLOOR)" || {
    echo "coverage-floor: COVERAGE_FLOOR is not set in scripts/coverage.conf" >&2
    exit 2
  }
fi
[[ $floor =~ ^[0-9]+(\.[0-9]+)?$ ]] || {
  echo "coverage-floor: the floor must be a plain number of percent, got '$floor'" >&2
  exit 2
}

if [[ ! -s $report ]]; then
  echo "coverage-floor: no LuaCov report at $report (missing or empty); the instrument measured nothing" >&2
  exit 1
fi

# The summary line is the last one that starts with Total; its last field is the percent.
pct="$(awk '$1 == "Total" { value = $NF } END { if (value != "") print value }' "$report")"
pct="${pct%\%}"
if [[ -z $pct ]]; then
  echo "coverage-floor: $report has no Total line; the instrument measured nothing" >&2
  exit 1
fi

if awk -v x="$pct" -v f="$floor" 'BEGIN { exit !(x + 0 >= f + 0) }'; then
  echo "coverage $pct% meets the $floor% floor"
  exit 0
fi
echo "coverage $pct% is below the $floor% floor" >&2
exit 1
