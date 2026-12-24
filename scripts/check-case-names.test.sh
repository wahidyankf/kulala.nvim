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

fixture="$work/repo"
reset_fixture() {
  rm -rf -- "$fixture"
  mkdir -p "$fixture/src/lib"
  git init -q "$fixture"
}
add() {
  mkdir -p "$(dirname -- "$fixture/$1")"
  printf '%s\n' "$2" > "$fixture/$1"
  git -C "$fixture" add -- "$1"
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

if ((failures > 0)); then
  printf 'check-case-names test: %s failure(s)\n' "$failures" >&2
  exit 1
fi
printf 'check-case-names test: all cases pass\n'
