#!/usr/bin/env bash
# Fixture tests for scripts/format-verify.sh (contract C6, C8): a clean tree passes, a failing stylua --check fails the
# gate, and a replay that rewrites a file fails it with 'changes when formatted'. Each fixture is a temporary git
# repository with a Lua file in the root (lazy.lua) and one nested (lua/a/b.lua), the layout the replay once broke on.
# A stub stylua stands in for the pinned one. FORMAT_VERIFY_SCRIPT, when set, is the script under test.
# Fixtures are built under TMPDIR (default /var/tmp) and removed on exit.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="${FORMAT_VERIFY_SCRIPT:-$here/format-verify.sh}"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/format-verify-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0
# A hook may export these, and they would point git at another repository.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE STUB_CHECK_EXIT STUB_REWRITE

# A stand-in for the pinned stylua. '--check -- FILES' exits STUB_CHECK_EXIT (default 0) and says so when it fails.
# Any other call is the replay: it exits 0 and, when STUB_REWRITE names a file, appends a line to that file.
stub="$work/stub-bin"
mkdir -p "$stub"
cat > "$stub/stylua" <<'STUB'
#!/usr/bin/env bash
if [[ ${1:-} == --check ]]; then
  code="${STUB_CHECK_EXIT:-0}"
  ((code == 0)) || echo "stub stylua: --check failed"
  exit "$code"
fi
if [[ -n ${STUB_REWRITE:-} ]]; then
  printf -- '-- reformatted\n' >> "$STUB_REWRITE"
fi
exit 0
STUB
chmod 755 "$stub/stylua"

# fixture NAME: a temporary git repository under $work/NAME with two tracked Lua files and a stylua.toml. Sets REPO.
fixture() {
  REPO="$work/$1"
  mkdir -p "$REPO/lua/a"
  printf 'local M = {}\n\nreturn M\n' > "$REPO/lazy.lua"
  printf 'local b = {}\n\nreturn b\n' > "$REPO/lua/a/b.lua"
  printf 'column_width = 100\n' > "$REPO/stylua.toml"
  git init -q "$REPO"
  git -C "$REPO" add -- lazy.lua lua/a/b.lua stylua.toml
}

# check LABEL WANT_EXIT WANT_TEXT [VAR=VALUE...]: runs the checker in REPO with the stub first on PATH. The exit status
# must match, and WANT_TEXT, when not empty, must appear in its output.
check() {
  local label=$1 want_exit=$2 want_text=$3 out got
  shift 3
  cases=$((cases + 1))
  out="$(cd "$REPO" && env PATH="$stub:$PATH" "$@" bash "$checker" 2>&1)"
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

fixture clean
check "a clean tree passes, root and nested files alike" 0 \
  "2 tracked Lua file(s) pass stylua --check; the replay changes nothing"

fixture check-fails
check "a failing stylua --check fails the gate" 1 "stub stylua: --check failed" STUB_CHECK_EXIT=1

fixture rewrite
check "a replay that rewrites a nested file fails the gate" 1 "lua/a/b.lua changes when formatted" \
  STUB_REWRITE=lua/a/b.lua

printf 'format-verify.test: %d case(s), %d failure(s)\n' "$cases" "$failures"
[[ $failures -eq 0 ]]
