#!/usr/bin/env bash
# Red and green fixtures for scripts/check-wiring.sh: a clean repository, then one case per rule (W01 to W10), the
# planted pre-push test entry, malformed registry rows, and usage errors. Fixtures are built under TMPDIR (default
# /var/tmp) and removed on exit.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="$here/check-wiring.sh"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/check-wiring-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0

row() { printf '%s\t%s\t%s\t%s\n' "$@"; }

# fixture NAME: a clean repository under $work/NAME. Sets FIX to its path.
fixture() {
  FIX="$work/$1"
  mkdir -p "$FIX/scripts" "$FIX/.githooks" "$FIX/.github/workflows"
  {
    row pre-commit fmt format 'echo format'
    row commit-msg msg message-lint 'echo message'
    row pre-push leak leak-scan 'echo leak'
    row pull-request a1 check 'echo one'
    row pull-request a2 test 'echo two'
  } > "$FIX/scripts/gates.tsv"
  printf 'YAMLLINT_VERSION=1.38.0\n' > "$FIX/scripts/tool-pins.conf"
  for s in pre-commit commit-msg pre-push; do hook "$s" "exec bash scripts/run.sh gate $s"; done
  ci green
  e2e green
}

# hook SURFACE LINE: writes .githooks/SURFACE with LINE as its command, executable.
hook() {
  printf '#!/usr/bin/env bash\nset -e\n%s\n' "$2" > "$FIX/.githooks/$1"
  chmod 755 "$FIX/.githooks/$1"
}

# ci VARIANT: writes the one workflow of a fixture. Variants change one thing each.
ci() {
  local one='      - name: one
        run: bash scripts/run.sh gate pull-request --entry a1'
  local two='      - name: two
        run: bash scripts/run.sh gate pull-request --entry a2'
  local install='      - name: install
        run: pip install yamllint==1.38.0'
  local head='name: ci
on: pull_request
jobs:
  gate:
    steps:'
  case "$1" in
  green) printf '%s\n%s\n%s\n%s\n' "$head" "$one" "$two" "$install" ;;
  missing) printf '%s\n%s\n%s\n' "$head" "$one" "$install" ;;
  twice) printf '%s\n%s\n%s\n%s\n      - name: again\n        run: bash scripts/run.sh gate pull-request --entry a1\n' "$head" "$one" "$two" "$install" ;;
  raw) printf '%s\n%s\n%s\n%s\n      - name: raw\n        run: echo one\n' "$head" "$one" "$two" "$install" ;;
  nightly) printf '%s\n%s\n%s\n%s\n      - name: nightly\n        run: bash scripts/run.sh gate nightly\n' "$head" "$one" "$two" "$install" ;;
  undeclared-entry) printf '%s\n%s\n%s\n%s\n      - name: ghost\n        run: bash scripts/run.sh gate pull-request --entry a9\n' "$head" "$one" "$two" "$install" ;;
  no-pull-request) printf '%s\n      - name: install\n        run: pip install yamllint==1.38.0\n' "$head" ;;
  continue) printf '%s\n      - name: one\n        continue-on-error: true\n        run: bash scripts/run.sh gate pull-request --entry a1\n%s\n%s\n' "$head" "$two" "$install" ;;
  or-true) printf '%s\n      - name: one\n        run: bash scripts/run.sh gate pull-request --entry a1 || true\n%s\n%s\n' "$head" "$two" "$install" ;;
  set-e) printf '%s\n      - name: one\n        run: set +e; bash scripts/run.sh gate pull-request --entry a1\n%s\n%s\n' "$head" "$two" "$install" ;;
  old-pin) printf '%s\n%s\n%s\n      - name: install\n        run: pip install yamllint==1.37.0\n' "$head" "$one" "$two" ;;
  *) echo "unknown ci variant $1" >&2; exit 1 ;;
  esac > "$FIX/.github/workflows/ci.yml"
}

# e2e VARIANT: writes the end-to-end workflow of a fixture. Green runs test:e2e; renamed runs another target.
e2e() {
  local head='name: e2e
on: workflow_dispatch
jobs:
  test-e2e:
    steps:'
  case "$1" in
  green) printf '%s\n      - name: e2e\n        run: bash scripts/run.sh test:e2e\n' "$head" ;;
  renamed) printf '%s\n      - name: e2e\n        run: bash scripts/run.sh test:integration\n' "$head" ;;
  *) echo "unknown e2e variant $1" >&2; exit 1 ;;
  esac > "$FIX/.github/workflows/e2e.yml"
}

# trigger VARIANT: writes .github/workflows/release.yml, the workflow the W09 cases vary by its trigger.
trigger() {
  local jobs='jobs:
  create-release:
    steps:
      - name: release
        run: echo release'
  case "$1" in
  commented) printf '%s\n%s\n%s\n' 'name: release' '# on: push' "$jobs" ;;
  missing) printf '%s\n%s\n' 'name: release' "$jobs" ;;
  double-quoted) printf '%s\n%s\n%s\n' 'name: release' '"on": push' "$jobs" ;;
  single-quoted) printf '%s\n%s\n%s\n' 'name: release' "'on': push" "$jobs" ;;
  inline) printf '%s\n' 'name: release' 'on: push' "$jobs" ;;
  flow) printf '%s\n' 'name: release' 'on: [push, pull_request]' "$jobs" ;;
  block) printf '%s\n' 'name: release' 'on:' '  push:' "    tags: ['v*']" "$jobs" ;;
  commented-events) printf '%s\n' 'name: release' 'on:' '  # push:' "  #   tags: ['v*']" "$jobs" ;;
  *) echo "unknown trigger variant $1" >&2; exit 1 ;;
  esac > "$FIX/.github/workflows/release.yml"
}

# doc VARIANT: writes .github/workflows/release.yml with one trigger, varying its YAML document markers (W10).
doc() {
  local jobs='jobs:
  create-release:
    steps:
      - name: release
        run: echo release'
  case "$1" in
  two-starts) printf '%s\n' '---' '# note' '---' 'name: release' 'on: push' "$jobs" ;;
  one-start) printf '%s\n' '---' '# note' 'name: release' 'on: push' "$jobs" ;;
  no-start) printf '%s\n' 'name: release' 'on: push' "$jobs" ;;
  end-then-content) printf '%s\n' 'name: release' 'on: push' '...' "$jobs" ;;
  *) echo "unknown doc variant $1" >&2; exit 1 ;;
  esac > "$FIX/.github/workflows/release.yml"
}

# check LABEL DIR WANT_EXIT [TEXT...]: runs the checker on DIR; the exit status and each TEXT must match.
check() {
  local label=$1 dir=$2 want=$3 out rc=0 text ok=1
  shift 3
  cases=$((cases + 1))
  out="$(WIRING_ROOT="$dir" bash "$checker" 2>&1)" || rc=$?
  ((rc == want)) || ok=0
  for text in "$@"; do
    [[ $out == *"$text"* ]] || ok=0
  done
  if ((ok)); then
    echo "ok   $label (exit $rc)"
  else
    echo "FAIL $label: exit $rc, wanted $want, and output must contain: $*"
    printf '%s\n' "$out" | sed 's/^/     | /'
    failures=$((failures + 1))
  fi
}

fixture green
check "green repository is clean" "$FIX" 0 "clean"

fixture w01-missing; ci missing; check "W01: a pull-request entry with no workflow step" "$FIX" 1 "W01" "entry a2"
fixture w01-twice; ci twice; check "W01: a pull-request entry called by two steps" "$FIX" 1 "W01" "called by 2 workflow steps"
fixture w01-raw; ci raw; check "W01: a pull-request command run raw" "$FIX" 1 "W01" "raw run: line"
fixture w01-local; rm "$FIX/.githooks/pre-commit"; hook pre-commit "echo nothing"; check "W01: a local hook that calls no gate" "$FIX" 1 "W01" "no hook calls"
fixture w02-workflow; ci nightly; check "W02: a workflow names an undeclared surface" "$FIX" 1 "W02" "nightly"
fixture w02-entry; ci undeclared-entry; check "W02: a workflow passes an undeclared entry id" "$FIX" 1 "W02" "a9"
fixture w02-hook; hook pre-push "bash scripts/run.sh gate pre-rebase"; check "W02: a hook names an undeclared surface" "$FIX" 1 "W02" "pre-rebase"
fixture w03; ci no-pull-request; check "W03: pull-request has entries and no workflow calls it" "$FIX" 1 "W03"
fixture w04; rm "$FIX/.githooks/pre-push"; check "W04: a local surface with entries and no hook file" "$FIX" 1 "W04" "pre-push"
fixture w05-continue; ci continue; check "W05: a gate step with continue-on-error" "$FIX" 1 "W05" "continue-on-error"
fixture w05-or-true; ci or-true; check "W05: a gate step with || true" "$FIX" 1 "W05" "|| true"
fixture w05-set-e; ci set-e; check "W05: a gate step with set +e" "$FIX" 1 "W05" "set +e"
fixture w05-hook; hook pre-push "set +e
bash scripts/run.sh gate pre-push || true"; check "W05: a hook with set +e and || true" "$FIX" 1 "W05"
fixture w06; ci old-pin; check "W06: a workflow installs a version other than the pin" "$FIX" 1 "W06" "yamllint 1.37.0" "pins yamllint 1.38.0"
fixture w06-no-overlap; printf 'JQ_VERSION=1.8.1\n' > "$FIX/scripts/tool-pins.conf"; check "W06: no shared tool name reports nothing" "$FIX" 0 "clean"
fixture w07; row pre-push test test true >> "$FIX/scripts/gates.tsv"; check "W07: a planted pre-push test entry" "$FIX" 1 "W07" "test" "pre-push"
fixture w07-allowed; { printf '#allowed pre-push leak-scan,test\n'; row pre-push test test true; } >> "$FIX/scripts/gates.tsv"; check "W07: a '#allowed' override permits the type" "$FIX" 0 "clean"
fixture reg-malformed; row pre-push only-two >> "$FIX/scripts/gates.tsv"; check "REG: a registry row with too few fields" "$FIX" 1 "REG"
fixture reg-surface; row nightly nightly-run check true >> "$FIX/scripts/gates.tsv"; check "REG: an unknown surface in the registry" "$FIX" 1 "REG" "nightly"

fixture w08-missing; rm "$FIX/.github/workflows/e2e.yml"; check "W08: no end-to-end workflow" "$FIX" 1 "W08" "e2e.yml"
fixture w08-renamed; e2e renamed; check "W08: the end-to-end workflow runs another target" "$FIX" 1 "W08" "does not run"

fixture w09-commented; trigger commented; check "W09: a workflow whose on: block is commented out" "$FIX" 1 "W09" ".github/workflows/release.yml"
fixture w09-missing; trigger missing; check "W09: a workflow with no on: key" "$FIX" 1 "W09" ".github/workflows/release.yml"
fixture w09-double-quoted; trigger double-quoted; check "W09: a quoted \"on\": key is an active trigger" "$FIX" 0 "clean"
fixture w09-single-quoted; trigger single-quoted; check "W09: a quoted 'on': key is an active trigger" "$FIX" 0 "clean"
fixture w09-inline; trigger inline; check "W09: an inline on: value is an active trigger" "$FIX" 0 "clean"
fixture w09-flow; trigger flow; check "W09: a flow-style on: list is an active trigger" "$FIX" 0 "clean"
fixture w09-block; trigger block; check "W09: a block on: with an indented event is an active trigger" "$FIX" 0 "clean"
fixture w09-commented-events; trigger commented-events; check "W09: an on: block whose events are all commented out" "$FIX" 1 "W09" ".github/workflows/release.yml"
fixture w10-two-starts; doc two-starts; check "W10: a workflow with a second document start marker" "$FIX" 1 ".github/workflows/release.yml:3 W10" "GitHub rejects a multi-document workflow"
fixture w10-one-start; doc one-start; check "W10: one document start marker after comments is one document" "$FIX" 0 "clean"
fixture w10-no-start; doc no-start; check "W10: no document start marker is one document" "$FIX" 0 "clean"
fixture w10-end-then-content; doc end-then-content; check "W10: content after a document end marker" "$FIX" 1 ".github/workflows/release.yml:4 W10" "line 3"

check "usage: an unknown root is a usage error" "$work/does-not-exist" 2
out="$(bash "$checker" extra 2>&1)" && rc=0 || rc=$?
cases=$((cases + 1))
if ((rc == 2)); then echo "ok   usage: an argument is a usage error (exit 2)"; else echo "FAIL usage: an argument gave exit $rc"; failures=$((failures + 1)); fi

echo "check-wiring.test: $cases case(s), $failures failure(s)"
((failures == 0))
