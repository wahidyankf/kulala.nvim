#!/usr/bin/env bash
# pull-request js-lint: the canonical oxlint configuration (.oxlintrc.json) over every tracked JavaScript and TypeScript file
# this repository owns. Every category runs at error, the type-aware rules run, and --deny-warnings makes any finding fail
# the gate. .oxlintrc.json excludes the plugin runtime engine sources, the fixtures, and the vendored and generated trees.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

command -v oxlint > /dev/null 2>&1 || {
  echo "js-lint: oxlint is not on PATH; run scripts/bootstrap.sh" >&2
  exit 127
}
# Type-aware mode runs tsgolint from the PATH next to oxlint.
command -v tsgolint > /dev/null 2>&1 || {
  echo "js-lint: tsgolint is not on PATH; run scripts/bootstrap.sh" >&2
  exit 127
}

list="$(mktemp "${TMPDIR:-/var/tmp}/js-lint.XXXXXX")"
trap 'rm -f "$list"' EXIT
git ls-files -z -- '*.js' '*.mjs' '*.cjs' '*.jsx' '*.ts' '*.tsx' '*.mts' '*.cts' > "$list"
mapfile -d '' -t files < "$list"
((${#files[@]} > 0)) || {
  echo "js-lint: no tracked files in scope"
  exit 0
}

oxlint -c .oxlintrc.json --deny-warnings --type-aware "${files[@]}"
echo "js-lint: oxlint passes over the ${#files[@]} listed JavaScript and TypeScript file(s), with the configuration ignores applied"
