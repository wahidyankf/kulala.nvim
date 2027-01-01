#!/usr/bin/env bash
# The runner: the one entrypoint for gates and standard test targets (contract C1). Hooks and the pull-request
# workflow call it; neither copies a command list. Usage:
#   run.sh gate <surface> [--entry <id>] [-- args...]  run a surface's registry entries, in declaration order
#   run.sh list                                        print the registry and the test targets
#   run.sh wiring | health | bootstrap                 the wiring check, hook health, the pinned-tool bootstrap
#   run.sh script-tests                                the self-tests of scripts/*.test.sh
#   run.sh test:quick | test:integration | test:e2e | test:behaviour:coverage
# test:e2e is not a registry entry: its workflow runs it on a schedule and on main, never per pull request. Typecheck is
# a registry entry, the typecheck gate (scripts/typecheck.sh), not a test target.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export TMPDIR="${TMPDIR:-/var/tmp}"
# Pinned tools (busted, stylua, luacheck, yamllint, vale, ...) come first on PATH, as scripts/tests.sh does.
export PATH="$ROOT/.tests/tools/bin:$PATH"
REGISTRY="$ROOT/scripts/gates.tsv"
# The pre-push input file. The EXIT trap expands this global, not a local of gate(): gate() returns before the script
# exits, so a trap that names its local would fail under set -u on the success path.
RUN_PRE_PUSH_INPUT=""
trap 'rm -f -- "${RUN_PRE_PUSH_INPUT:-}"' EXIT
# shellcheck source=registry-lib.sh
. "$ROOT/scripts/registry-lib.sh"

die() {
  printf 'run: %s\n' "$*" >&2
  exit 2
}

usage() {
  cat >&2 <<'USAGE'
Usage:
  scripts/run.sh gate <surface> [--entry <id>] [-- args...]
  scripts/run.sh list
  scripts/run.sh wiring | health | bootstrap
  scripts/run.sh script-tests
  scripts/run.sh test:quick | test:integration | test:e2e | test:behaviour:coverage
Surfaces: pre-commit commit-msg pre-push pull-request
USAGE
}

# run_one ID COMMAND INPUT [args...]: runs one entry from the repository root with INPUT as its standard input.
# A failing entry stops the runner with the entry's own status.
run_one() {
  local id=$1 cmd=$2 input=$3 rc=0
  shift 3
  printf '[gate] %s\n' "$id"
  bash -c "$cmd" "$id" "$@" < "$input" || rc=$?
  if ((rc != 0)); then
    printf '[gate] %s failed (exit %d)\n' "$id" "$rc"
    exit "$rc"
  fi
}

# registry_rows: prints each entry row, skipping comments and blank lines.
registry_rows() {
  local line
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -z $line || $line == '#'* ]] && continue
    registry_split "$line" || die "malformed registry row (need surface, id, type, command): $line"
    printf '%s\n' "$line"
  done < "$REGISTRY"
}

# run_entry ID: runs one registry entry by its id, whatever surface declares it.
run_entry() {
  local row
  while IFS= read -r row; do
    registry_split "$row" || continue
    if [[ $R_ID == "$1" ]]; then
      run_one "$R_ID" "$R_CMD" /dev/null
      return 0
    fi
  done < <(registry_rows)
  die "no registry entry named '$1'"
}

# gate SURFACE [--entry ID] [-- args...]: runs the entries of one surface. Only pre-push reads standard input (Git's
# ref lines), and each of its entries receives a copy of it.
gate() {
  [[ $# -ge 1 ]] || die "gate needs a surface: $REGISTRY_SURFACES"
  local surface=$1 only="" row input=/dev/null i
  shift
  case " $REGISTRY_SURFACES " in
  *" $surface "*) ;;
  *) die "unknown surface '$surface'; surfaces: $REGISTRY_SURFACES" ;;
  esac
  while (($# > 0)); do
    case "$1" in
    --entry)
      (($# >= 2)) || die "--entry needs an id"
      only=$2
      shift 2
      ;;
    --)
      shift
      break
      ;;
    *) die "unrecognized argument: $1" ;;
    esac
  done

  local -a ids=() cmds=()
  while IFS= read -r row; do
    registry_split "$row" || true
    [[ $R_SURFACE == "$surface" ]] || continue
    [[ -z $only || $R_ID == "$only" ]] || continue
    ids+=("$R_ID")
    cmds+=("$R_CMD")
  done < <(registry_rows)
  local suffix=""
  if [[ -n $only ]]; then suffix=" with id '$only'"; fi
  ((${#ids[@]} > 0)) || die "no registry entry for surface '$surface'$suffix"

  if [[ $surface == pre-push ]]; then
    RUN_PRE_PUSH_INPUT="$(mktemp "$TMPDIR/run-pre-push.XXXXXX")"
    input=$RUN_PRE_PUSH_INPUT
    cat > "$input"
  fi
  for i in "${!ids[@]}"; do
    run_one "${ids[$i]}" "${cmds[$i]}" "$input" "$@"
  done
  printf '[gate] %s passed: %d entries\n' "$surface" "${#ids[@]}"
}

list() {
  printf '%-13s %-20s %-13s %s\n' SURFACE ID TYPE COMMAND
  local row target
  while IFS= read -r row; do
    registry_split "$row" || true
    printf '%-13s %-20s %-13s %s\n' "$R_SURFACE" "$R_ID" "$R_TYPE" "$R_CMD"
  done < <(registry_rows)
  printf '\n%-24s %s\n' TARGET COMMAND
  for target in test:quick test:integration test:e2e test:behaviour:coverage; do
    printf '%-24s %s\n' "$target" "bash scripts/run.sh $target"
  done
}

# script-tests: runs every scripts/*.test.sh self-test in name order. It fails, and names each failing file, if any
# one fails.
script_tests() {
  local t failed=""
  local -a tests=("$ROOT"/scripts/*.test.sh)
  [[ -e ${tests[0]} ]] || die "script-tests: no scripts/*.test.sh"
  for t in "${tests[@]}"; do
    printf '[script-tests] %s\n' "${t#"$ROOT"/}"
    bash "$t" || failed+=" ${t#"$ROOT"/}"
  done
  if [[ -n $failed ]]; then
    printf 'run: script-tests failed:%s\n' "$failed" >&2
    exit 1
  fi
  printf '[script-tests] passed: %d files\n' "${#tests[@]}"
}

# test:behaviour:coverage: the static behaviour-corpus check. It runs no test.
test_behaviour_coverage() {
  "$ROOT/rhino" behaviour coverage validate --root "$ROOT"
}

# test:quick: the fast local set, in the contract's order (C14). The lint entries run from the registry, so their commands
# are declared once. The unit run is instrumented (C15); the floor reads its report alone. The html-minifier-swc test is a
# plain node script, so node runs it directly. The typecheck gate is a registry entry, not a test target.
test_quick() {
  run_entry lint-luacheck
  run_entry lint-yamllint
  bash scripts/unit.sh
  bash scripts/js-engine-test.sh
  bash scripts/fmt-overlay-test.sh
  node docs/packages/html-minifier-swc/index.test.js
  bash scripts/check-case-names.sh
  bash scripts/coverage-floor.sh "$ROOT/.tests/coverage/luacov.report.out"
  test_behaviour_coverage
}

# test:integration: the functional and integration suites, whichever exist. They run without coverage.
test_integration() {
  local -a dirs=()
  local d
  for d in tests/functional tests/integration; do
    if [[ -d $d ]]; then dirs+=("$d"); fi
  done
  ((${#dirs[@]} > 0)) || die "test:integration: neither tests/functional nor tests/integration exists"
  bash scripts/tests.sh paths "${dirs[@]}"
}

# test:e2e: the end-to-end suite in tests/e2e. Each test sends a real request, through the real curl, to a loopback server
# that it starts, so no internet is needed. It runs without coverage. Only the scheduled and main-branch workflow calls it.
test_e2e() {
  [[ -d tests/e2e ]] || die "test:e2e: tests/e2e does not exist"
  bash scripts/tests.sh paths tests/e2e
}

main() {
  local cmd="${1:-}"
  shift || true
  case "$cmd" in
  gate) gate "$@" ;;
  list) list ;;
  wiring) exec bash "$ROOT/scripts/check-wiring.sh" ;;
  health) exec bash "$ROOT/scripts/health.sh" ;;
  bootstrap) exec bash "$ROOT/scripts/bootstrap.sh" ;;
  test:quick) test_quick ;;
  test:integration) test_integration ;;
  test:e2e) test_e2e ;;
  test:behaviour:coverage) test_behaviour_coverage ;;
  script-tests) script_tests ;;
  *)
    usage
    exit 2
    ;;
  esac
}

main "$@"
