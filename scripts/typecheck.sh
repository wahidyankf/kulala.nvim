#!/usr/bin/env bash
# pull-request typecheck: tsc over the root project (tsconfig.json, every checked JavaScript and TypeScript file this
# repository owns) and the docs project (docs/tsconfig.json). Each runs the TypeScript that bootstrap installs from its
# frozen lockfile. Nothing is emitted, and any type error fails the gate.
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
