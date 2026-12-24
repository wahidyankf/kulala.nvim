#!/usr/bin/env bash
# test:quick step: the converter overlay matches the hashes in its manifest. The build copies exactly these reviewed bytes,
# so a file that differs from its recorded hash fails here before any build runs.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OVERLAY="$ROOT/lua/kulala/formatter/fmt-overlay"

list="$(mktemp "${TMPDIR:-/var/tmp}/fmt-overlay-test.XXXXXX")"
trap 'rm -f "$list"' EXIT
node -p "Object.entries(require('$OVERLAY/manifest.json').files).map(([file, digest]) => digest + '  ' + file).join('\n')" > "$list"
(cd "$OVERLAY" && shasum -a 256 -c "$list" > /dev/null) || {
  echo "fmt-overlay-test: an overlay file does not match manifest.json" >&2
  exit 1
}
echo "fmt-overlay-test: $(wc -l < "$list" | tr -d ' ') overlay file(s) match manifest.json"
