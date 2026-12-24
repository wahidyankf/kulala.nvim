#!/usr/bin/env bash
# pull-request typecheck: tsc over the root project (tsconfig.json, every checked JavaScript and TypeScript file this
# repository owns), the docs project (docs/tsconfig.json), the script engine library
# (lua/kulala/parser/scripts/engines/javascript/lib/tsconfig.json), and the converter overlay files this repository owns
# (lua/kulala/formatter/fmt-overlay/tsconfig.typecheck.json, which enforces the strict options). The docs project and the overlay run the TypeScript from their own frozen
# lockfiles; the engine library runs the root TypeScript, which its lockfile pins to the same version. Nothing is emitted,
# and any type error fails the gate.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

for project in . docs; do
  tsc="$project/node_modules/.bin/tsc"
  [[ -x $tsc ]] || {
    echo "typecheck: $tsc is missing; run scripts/bootstrap.sh" >&2
    exit 127
  }
  "$tsc" -p "$project/tsconfig.json"
  echo "typecheck: tsc passes for $project/tsconfig.json"
done

lib="lua/kulala/parser/scripts/engines/javascript/lib"
tsc="./node_modules/.bin/tsc"
[[ -x $tsc ]] || {
  echo "typecheck: $tsc is missing; run scripts/bootstrap.sh" >&2
  exit 127
}
"$tsc" -p "$lib/tsconfig.json"
echo "typecheck: tsc passes for $lib/tsconfig.json"

overlay="lua/kulala/formatter/fmt-overlay"
otsc="$overlay/node_modules/.bin/tsc"
[[ -x $otsc ]] || {
  echo "typecheck: $otsc is missing; run scripts/bootstrap.sh" >&2
  exit 127
}
"$otsc" -p "$overlay/tsconfig.typecheck.json" --noEmit
echo "typecheck: tsc passes for $overlay/tsconfig.typecheck.json"
