#!/usr/bin/env bash

export TERM=xterm-color

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

# Pinned tools (busted, stylua, prettier, jq, xmllint, yamllint) come first on PATH; scripts/bootstrap.sh fills them.
export PATH="$ROOT/.tests/tools/bin:$PATH"

if ! command -v nvim &> /dev/null; then
  echo "nvim is not installed"
  exit 1
fi

# KULALA_TEST_TIMEOUT: the wall-clock limit, in seconds, of one nvim test process (default 1200). A run that reaches it
# is stopped and exits 124, so a hung test fails the gate instead of hanging it.
TEST_LIMIT="${KULALA_TEST_TIMEOUT:-1200}"

# nvim_limited ARGS...: runs nvim under timeout and returns its status.
nvim_limited() {
  if [[ ! $TEST_LIMIT =~ ^[1-9][0-9]*$ ]]; then
    echo "tests: KULALA_TEST_TIMEOUT must be a whole number of seconds above zero, got '$TEST_LIMIT'" >&2
    return 2
  fi
  local rc=0
  timeout --kill-after=10 "$TEST_LIMIT" nvim "$@" || rc=$?
  if ((rc == 124)); then
    echo "tests: the test process ran past its ${TEST_LIMIT}s limit (KULALA_TEST_TIMEOUT) and was stopped; exit 124" >&2
  fi
  return "$rc"
}

run() {
  nvim --version
  if [[ -n $1 ]]; then
    nvim_limited -l tests/minit.lua tests --filter "$1"
  else
    nvim_limited -l tests/minit.lua tests --shuffle-tests -o utfTerminal -Xoutput --color -v
  fi
}

# paths DIR...: busted over the given test directories (scripts/run.sh uses this for the standard test targets).
paths() {
  nvim --version
  nvim_limited -l tests/minit.lua "$@" --shuffle-tests -o utfTerminal -Xoutput --color -v
}

case "${1:-run}" in
  "run")
    shift
    run "$*"
    ;;
  "paths")
    shift
    [[ $# -gt 0 ]] || { echo "Usage: $0 paths DIR..."; exit 1; }
    paths "$@"
    ;;
  *)
    echo "Usage: $0 [run] [filter] | paths DIR..."
    exit 1
    ;;
esac
