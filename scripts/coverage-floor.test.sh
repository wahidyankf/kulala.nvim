#!/usr/bin/env bash
# Fixture tests for scripts/coverage-floor.sh (contract C15): red below the floor, green at and above it, and red for a
# missing, empty or summary-less report. Fixtures are built under TMPDIR (default /var/tmp) and removed on exit.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="$here/coverage-floor.sh"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/coverage-floor-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0

# report NAME PERCENT: a LuaCov-shaped report whose summary line reads PERCENT.
report() {
  {
    printf '%s\n' "/repo/lua/kulala/db/init.lua                                        10     0   100.00%"
    printf '%s\n' "-------------------------------------------------------------------------------"
    printf 'Total                                                                      %4d  %5d   %s%%\n' 10 0 "$2"
  } > "$work/$1"
}

# check LABEL WANT_EXIT WANT_TEXT ARGS...: runs the checker; WANT_TEXT, when not empty, must appear in its output.
check() {
  local label=$1 want_exit=$2 want_text=$3 out got
  shift 3
  cases=$((cases + 1))
  out="$(bash "$checker" "$@" 2>&1)"
  got=$?
  if [[ $got -ne $want_exit ]]; then
    failures=$((failures + 1))
    printf 'FAIL %s: exit %d, want %d (%s)\n' "$label" "$got" "$want_exit" "$out"
  elif [[ -n $want_text && $out != *"$want_text"* ]]; then
    failures=$((failures + 1))
    printf 'FAIL %s: output lacks "%s" (%s)\n' "$label" "$want_text" "$out"
  else
    printf 'ok   %s\n' "$label"
  fi
}

report below.report 98.99
report at.report 99.00
report above.report 100.00
report zero.report 0.00
: > "$work/empty.report"
printf 'no summary here\n' > "$work/nosummary.report"

check "below the floor fails with the message" 1 "coverage 98.99% is below the 99% floor" "$work/below.report" 99
check "at the floor passes" 0 "meets the 99% floor" "$work/at.report" 99
check "above the floor passes" 0 "meets the 99% floor" "$work/above.report" 99
check "zero coverage fails" 1 "coverage 0.00% is below the 99% floor" "$work/zero.report" 99
check "missing report fails" 1 "missing or empty" "$work/absent.report" 99
check "empty report fails" 1 "missing or empty" "$work/empty.report" 99
check "report without a Total line fails" 1 "no Total line" "$work/nosummary.report" 99
check "the floor defaults to COVERAGE_FLOOR in scripts/coverage.conf" 1 "is below the 99% floor" "$work/below.report"
check "a non-numeric floor is a usage error" 2 "plain number" "$work/at.report" high
check "no report argument is a usage error" 2 "usage"

printf 'coverage-floor.test: %d case(s), %d failure(s)\n' "$cases" "$failures"
[[ $failures -eq 0 ]]
