#!/usr/bin/env bash
# test:quick step: the script engine parity test. It installs the engine's frozen pnpm lock without lifecycle scripts,
# builds the bundles that the Lua engine loads, and runs the parity cases against them. It needs pnpm and node on PATH.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="$ROOT/lua/kulala/parser/scripts/engines/javascript/lib"

pnpm --dir "$LIB" install --frozen-lockfile --ignore-scripts --reporter silent > /dev/null || {
  echo "js-engine-test: pnpm install failed for the engine library" >&2
  exit 1
}
pnpm --dir "$LIB" run build > /dev/null || {
  echo "js-engine-test: the engine bundles did not build" >&2
  exit 1
}
pnpm --dir "$LIB" run test
