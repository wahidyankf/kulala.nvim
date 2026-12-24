#!/usr/bin/env bash
# test:quick step: the converter overlay matches the hashes in its manifest, and the commit it was written for is the one
# the repository pins. The build copies exactly these reviewed bytes over one submodule commit, so a file that differs from
# its recorded hash, or an overlay written for another commit, fails here before any build runs.
# FMT_OVERLAY_ROOT, when set, replaces the repository root (scripts/fmt-overlay-test.test.sh uses a fixture).
set -euo pipefail

ROOT="${FMT_OVERLAY_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
OVERLAY="$ROOT/lua/kulala/formatter/fmt-overlay"

list="$(mktemp "${TMPDIR:-/var/tmp}/fmt-overlay-test.XXXXXX")"
trap 'rm -f "$list"' EXIT
node -p "Object.entries(require('$OVERLAY/manifest.json').files).map(([file, digest]) => digest + '  ' + file).join('\n')" > "$list"
(cd "$OVERLAY" && shasum -a 256 -c "$list" > /dev/null) || {
  echo "fmt-overlay-test: an overlay file does not match manifest.json" >&2
  exit 1
}

# The overlay replaces whole files of the submodule, so it is only correct for the commit it was written against. That
# commit (vendor_commit), the pin in tool-pins.conf, and the submodule commit that the index records must all be the same.
vendor="$(node -p "require('$OVERLAY/manifest.json').vendor_commit")"
pinned="$(sed -n 's/^KULALA_FMT_COMMIT=//p' "$ROOT/scripts/tool-pins.conf")"
recorded="$(git -C "$ROOT" ls-files -s -- fmt | awk '{print $2}')"
if [[ $vendor != "$pinned" ]] || [[ $vendor != "$recorded" ]]; then
  echo "fmt-overlay-test: vendor_commit $vendor must equal the pinned fmt commit $pinned and the submodule commit $recorded" >&2
  exit 1
fi

echo "fmt-overlay-test: $(wc -l < "$list" | tr -d ' ') overlay file(s) match manifest.json"
