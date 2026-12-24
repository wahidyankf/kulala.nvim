#!/usr/bin/env bash
# Fixture tests for scripts/js-lint.sh (contract C6, C8): the gate fails when oxlint or tsgolint is missing, passes when
# oxlint exits 0 over the tracked files in scope, and fails when oxlint reports a finding. Stub oxlint and tsgolint stand in for the
# pinned tools and record their arguments. JS_LINT_SCRIPT, when set, is the script under test.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="${JS_LINT_SCRIPT:-$here/js-lint.sh}"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/js-lint-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0
# A hook may export these, and they would point git at another repository.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE STUB_LINT_EXIT
# The fixture is a repository of its own: the ceiling keeps git from finding an outer one, and no user or system git
# configuration reaches it.
export GIT_CEILING_DIRECTORIES="$work"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null

stub="$work/stub-bin"
mkdir -p "$stub"
cat > "$stub/oxlint" << 'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
code="${STUB_LINT_EXIT:-0}"
((code == 0)) || echo "stub oxlint: 1 finding"
exit "$code"
STUB
cat > "$stub/tsgolint" << 'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod 755 "$stub/oxlint" "$stub/tsgolint"

# fixture: a temporary git repository with a docs/ TypeScript file and the lint configuration.
REPO="$work/repo"
mkdir -p "$REPO/docs/src"
printf 'export const value = 1;\n' > "$REPO/docs/src/index.ts"
printf '{}\n' > "$REPO/.oxlintrc.json"
git init -q "$REPO" || {
  echo "FAIL fixture: git init failed" >&2
  exit 1
}
git -C "$REPO" add -- docs/src/index.ts .oxlintrc.json || {
  echo "FAIL fixture: git add failed" >&2
  exit 1
}
# The fixture must be the top level of its own repository, not a directory inside another one.
top="$(git -C "$REPO" rev-parse --show-toplevel 2> /dev/null)" || top=""
if [[ $top != "$(cd "$REPO" && pwd -P)" ]]; then
  echo "FAIL fixture: $REPO is not the top level of its own repository" >&2
  exit 1
fi

# check LABEL WANT_EXIT WANT_TEXT [VAR=VALUE...]: runs the checker in REPO with the stubs on PATH. The exit status must
# match, and WANT_TEXT, when not empty, must appear in its output.
check() {
  local label=$1 want_exit=$2 want_text=$3 out got
  shift 3
  cases=$((cases + 1))
  out="$(cd "$REPO" && env PATH="$stub:$PATH" STUB_LOG="$work/stub.log" "$@" bash "$checker" 2>&1)"
  got=$?
  if [[ $got -ne $want_exit ]]; then
    failures=$((failures + 1))
    printf 'FAIL %s: exit %d, want %d (%s)\n' "$label" "$got" "$want_exit" "$out"
  elif [[ -n $want_text && $out != *"$want_text"* ]]; then
    failures=$((failures + 1))
    printf 'FAIL %s: output lacks %s (%s)\n' "$label" "$want_text" "$out"
  else
    printf 'ok %s\n' "$label"
  fi
}

check "a clean tree passes" 0 "oxlint passes over" STUB_LINT_EXIT=0
check "an oxlint finding fails the gate" 1 "1 finding" STUB_LINT_EXIT=1

cases=$((cases + 1))
rm -f "$work/stub.log"
(cd "$REPO" && env PATH="$stub:$PATH" STUB_LOG="$work/stub.log" bash "$checker" > /dev/null 2>&1)
if ! grep -q -- '-c .oxlintrc.json --deny-warnings --type-aware' "$work/stub.log" 2> /dev/null || ! grep -q 'docs/src/index.ts' "$work/stub.log" 2> /dev/null; then
  failures=$((failures + 1))
  printf 'FAIL the tracked files are linted with the canonical configuration: %s\n' "$(cat "$work/stub.log" 2> /dev/null)"
else
  printf 'ok the tracked files are linted with the canonical configuration\n'
fi

# A PATH with no oxlint: the gate names the bootstrap and exits 127.
cases=$((cases + 1))
out="$(cd "$REPO" && env PATH="/usr/bin:/bin" bash "$checker" 2>&1)"
got=$?
if [[ $got -ne 127 || $out != *"run scripts/bootstrap.sh"* ]]; then
  failures=$((failures + 1))
  printf 'FAIL missing oxlint: exit %d (%s)\n' "$got" "$out"
else
  printf 'ok missing oxlint exits 127 and names the bootstrap\n'
fi

if ((failures > 0)); then
  printf 'js-lint.test: %d of %d case(s) failed\n' "$failures" "$cases"
  exit 1
fi
printf 'js-lint.test: %d case(s) passed\n' "$cases"
