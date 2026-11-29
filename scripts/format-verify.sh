#!/usr/bin/env bash
# pull-request: the verify-clean replay of scripts/format-staged.sh (contract C6, C8). Every tracked Lua file must pass
# stylua --check, and formatting a scratch copy of them must change nothing.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

command -v stylua > /dev/null 2>&1 || {
  echo "format-verify: stylua is not on PATH; run scripts/bootstrap.sh" >&2
  exit 127
}

list="$(mktemp "${TMPDIR:-/var/tmp}/format-verify-list.XXXXXX")"
scratch="$(mktemp -d "${TMPDIR:-/var/tmp}/format-verify.XXXXXX")"
trap 'rm -rf "$list" "$scratch"' EXIT
git ls-files -z -- '*.lua' > "$list"
mapfile -d '' -t lua < "$list"
((${#lua[@]} > 0)) || {
  echo "format-verify: no tracked Lua files"
  exit 0
}

stylua --check -- "${lua[@]}"

# The replay: the same formatter runs over a copy, which must leave every file unchanged.
cp stylua.toml "$scratch/"
for path in "${lua[@]}"; do
  mkdir -p "$scratch/$(dirname -- "$path")"
  cp -- "$path" "$scratch/$path"
done
(cd "$scratch" && stylua -- "${lua[@]}")
drift=0
for path in "${lua[@]}"; do
  if ! cmp -s -- "$path" "$scratch/$path"; then
    echo "format-verify: $path changes when formatted"
    drift=1
  fi
done
((drift == 0)) || exit 1
echo "format-verify: ${#lua[@]} tracked Lua file(s) pass stylua --check; the replay changes nothing"
