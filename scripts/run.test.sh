#!/usr/bin/env bash
# Fixture tests for the pre-push path of scripts/run.sh: the gate that .githooks/pre-push runs with Git's ref lines on
# standard input. Each fixture is a scratch git repository under TMPDIR holding a copy of scripts/run.sh and
# scripts/registry-lib.sh and a one-entry scripts/gates.tsv whose command is a stub. The cases check the exit status
# (the entry's own status on failure), that stderr never names an unbound variable, that the entry receives the pushed
# line on standard input, and that the runner's temporary input file is removed. Fixtures are built under TMPDIR
# (default /var/tmp) and removed on exit.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/run-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0
# A hook may export these, and they would point git at another repository.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE

sha=0123456789abcdef0123456789abcdef01234567
zeros=0000000000000000000000000000000000000000
pushed="refs/heads/x $sha refs/heads/x $zeros"
RC=0

# fixture NAME COMMAND: a scratch git repository under $work/NAME/repo with the runner, its registry library, and a
# gates.tsv holding one pre-push entry, 'stub', whose command is COMMAND.
fixture() {
  local repo="$work/$1/repo"
  mkdir -p "$repo/scripts"
  cp -- "$here/run.sh" "$repo/scripts/run.sh"
  cp -- "$here/registry-lib.sh" "$repo/scripts/registry-lib.sh"
  printf '# Scratch registry for run.test.\npre-push\tstub\tleak-scan\t%s\n' "$2" > "$repo/scripts/gates.tsv"
  git init -q "$repo"
}

# run_gate NAME: runs 'run.sh gate pre-push' in fixture NAME with the pushed line on standard input and TMPDIR set to
# $work/NAME/tmp. Sets RC; stdout and stderr go to $work/NAME/stdout and $work/NAME/stderr.
run_gate() {
  local dir="$work/$1"
  mkdir -p "$dir/tmp"
  printf '%s\n' "$pushed" | (cd "$dir/repo" && env TMPDIR="$dir/tmp" bash scripts/run.sh gate pre-push) > "$dir/stdout" 2> "$dir/stderr"
  RC=$?
}

# hygiene NAME: the problems every case shares. Stderr must not name an unbound variable, and no run-pre-push.* file may
# remain in the fixture's TMPDIR, whatever the entry's status was.
hygiene() {
  local dir="$work/$1" found
  if grep -q 'unbound variable' "$dir/stderr"; then
    printf ' stderr names an unbound variable (%s);' "$(tr '\n' ' ' < "$dir/stderr")"
  fi
  found="$(find "$dir/tmp" -mindepth 1 -maxdepth 1 -name 'run-pre-push.*' -print)"
  if [[ -n $found ]]; then
    printf ' temporary file left behind: %s;' "$found"
  fi
}

# finish LABEL PROBLEMS: counts one case and prints its verdict; PROBLEMS, when not empty, lists what failed.
finish() {
  cases=$((cases + 1))
  if [[ -z $2 ]]; then
    printf 'ok   %s\n' "$1"
  else
    failures=$((failures + 1))
    printf 'FAIL %s:%s\n' "$1" "$2"
  fi
}

# Case 1: a passing entry. The gate exits 0, reports one entry, and removes its temporary file.
fixture pass 'cat >/dev/null'
run_gate pass
problems=""
((RC == 0)) || problems+=" exit $RC, want 0;"
grep -qxF '[gate] pre-push passed: 1 entries' "$work/pass/stdout" || problems+=" stdout lacks the pass line;"
problems+="$(hygiene pass)"
finish "a passing entry exits 0, reports one entry, leaves no temporary file" "$problems"

# Case 2: a failing entry. The gate exits with the entry's own status, and still removes its temporary file.
fixture fail 'cat >/dev/null; exit 3'
run_gate fail
problems=""
((RC == 3)) || problems+=" exit $RC, want 3 (the entry's own status);"
grep -qxF '[gate] stub failed (exit 3)' "$work/fail/stdout" || problems+=" stdout lacks the failure line;"
problems+="$(hygiene fail)"
finish "a failing entry exits with its own status, leaves no temporary file" "$problems"

# Case 3: the entry receives the pushed line on standard input, byte for byte.
fixture receive 'cat > received-stdin.txt'
run_gate receive
printf '%s\n' "$pushed" > "$work/receive/expected"
problems=""
((RC == 0)) || problems+=" exit $RC, want 0;"
cmp -s "$work/receive/expected" "$work/receive/repo/received-stdin.txt" || problems+=" the entry did not receive the pushed line on standard input;"
problems+="$(hygiene receive)"
finish "the entry receives the pushed line on standard input" "$problems"

printf 'run.test: %d case(s), %d failure(s)\n' "$cases" "$failures"
[[ $failures -eq 0 ]]
