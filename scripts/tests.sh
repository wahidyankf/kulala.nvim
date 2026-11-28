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

run() {
  nvim --version
  if [[ -n $1 ]]; then
    nvim -l tests/minit.lua tests --filter "$1"
  else
    nvim -l tests/minit.lua tests --shuffle-tests -o utfTerminal -Xoutput --color -v
  fi
}

# paths DIR...: busted over the given test directories (scripts/run.sh uses this for the standard test targets).
paths() {
  nvim --version
  nvim -l tests/minit.lua "$@" --shuffle-tests -o utfTerminal -Xoutput --color -v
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
