#!/usr/bin/env bash
# Fixture tests for scripts/check-case-names.sh: a checkout whose names and module references agree passes; a tracked
# name that differs in case from its import, or a Lua require that names another case, fails and names the file. Each
# case runs in a fixture repository it creates and removes; the checkout under test is never written.
set -euo pipefail

while IFS= read -r name; do
  unset "$name"
done < <(git rev-parse --local-env-vars)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1

here=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
checker="$here/check-case-names.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/check-case-names-test.XXXXXX")
trap 'rm -rf -- "$work"' EXIT HUP INT TERM
failures=0

# The fixture is a repository of its own, isolated as the Git Fixture Isolation standard requires: the ceiling stops git's
# upward search at the canonical temporary root, GIT_DIR names the fixture's own repository on every git call, and each
# write first checks that git finds the fixture as its top level.
work_root=$(CDPATH='' cd -- "$work" && pwd -P)
export GIT_CEILING_DIRECTORIES="$work_root"

fixture="$work/repo"
git_fixture() {
  GIT_DIR="$fixture/.git" git -C "$fixture" "$@"
}
guard() {
  local top want
  top=$(git_fixture rev-parse --show-toplevel) || {
    printf 'fixture guard: %s is not a repository\n' "$fixture" >&2
    exit 1
  }
  top=$(CDPATH='' cd -- "$top" && pwd -P)
  want=$(CDPATH='' cd -- "$fixture" && pwd -P)
  if [[ $top != "$want" ]]; then
    printf 'fixture guard: git finds %s, not the fixture %s\n' "$top" "$want" >&2
    exit 1
  fi
}
reset_fixture() {
  rm -rf -- "$fixture"
  mkdir -p "$fixture/src/lib"
  git_fixture init -q
  guard
}
add() {
  guard
  mkdir -p "$(dirname -- "$fixture/$1")"
  printf '%s\n' "$2" > "$fixture/$1"
  git_fixture add -- "$1"
}
run_checker() {
  status=0
  output=$("$checker" "$fixture" 2>&1) || status=$?
}
expect() {
  local label=$1 want_status=$2 want_text=$3
  if [[ $status != "$want_status" ]]; then
    printf 'FAIL %s: exit %s, expected %s (%s)\n' "$label" "$status" "$want_status" "$output" >&2
    failures=$((failures + 1))
  elif [[ -n $want_text && $output != *"$want_text"* ]]; then
    printf 'FAIL %s: output lacks %s (%s)\n' "$label" "$want_text" "$output" >&2
    failures=$((failures + 1))
  else
    printf 'ok %s\n' "$label"
  fi
}

reset_fixture
add src/lib/client.ts 'export const Client = 1;'
add src/lib/utils.ts 'export const util = 1;'
add src/main.ts "import { Client } from './lib/client.js';
import { util } from './lib/utils.js';
export const main = [Client, util];"
run_checker
expect "names and imports that agree pass" 0 "case-names: checked"

reset_fixture
add src/lib/Client.ts 'export const Client = 1;'
add src/main.ts "import { Client } from './lib/client.js';
export const main = Client;"
run_checker
expect "an import that differs from the tracked name in case fails" 1 "./lib/client.js"

reset_fixture
add src/lib/client.ts 'export const Client = 1;'
add src/lua-user.lua 'local c = require("kulala.Client")'
add lua/kulala/client.lua 'return {}'
run_checker
expect "a Lua require that names another case fails" 1 "kulala.Client"

reset_fixture
guard
# The tracked name is src/lib/notes.md, which the index records by its blob; the disk holds the other case, Notes.md.
printf 'notes\n' > "$fixture/src/lib/Notes.md"
blob=$(printf 'notes\n' | git_fixture hash-object -w --stdin)
git_fixture update-index --add --cacheinfo "100644,$blob,src/lib/notes.md"
guard
run_checker
expect "a tracked name that differs in case from its disk name fails" 1 "src/lib/notes.md"

if ((failures > 0)); then
  printf 'check-case-names test: %s failure(s)\n' "$failures" >&2
  exit 1
fi
printf 'check-case-names test: all cases pass\n'
