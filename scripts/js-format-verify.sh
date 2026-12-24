#!/usr/bin/env bash
# pull-request js-format: oxfmt --check over the JavaScript and TypeScript files, every tracked package.json and tsconfig.json at any depth, and the lint and format configuration that this repository owns.
# .oxfmtrc.json excludes the plugin runtime packages and the test fixtures, which their owners format. Nothing is rewritten.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

command -v oxfmt > /dev/null 2>&1 || {
  echo "js-format: oxfmt is not on PATH; run scripts/bootstrap.sh" >&2
  exit 127
}

list="$(mktemp "${TMPDIR:-/var/tmp}/js-format-verify.XXXXXX")"
trap 'rm -f "$list"' EXIT
git ls-files -z -- '*.js' '*.mjs' '*.cjs' '*.jsx' '*.ts' '*.tsx' '*.mts' '*.cts' \
  ':(glob)**/package.json' ':(glob)**/tsconfig.json' .oxlintrc.json .oxfmtrc.json > "$list"
mapfile -d '' -t files < "$list"
((${#files[@]} > 0)) || {
  echo "js-format: no tracked files in scope"
  exit 0
}

oxfmt --check --config .oxfmtrc.json "${files[@]}"
echo "js-format: ${#files[@]} tracked file(s) in scope pass oxfmt --check"
