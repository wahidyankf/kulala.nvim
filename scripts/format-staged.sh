#!/usr/bin/env bash
# pre-commit: formats the staged Lua files with the pinned StyLua and restages them. Rewriting and restaging is the one
# kind of work this surface holds (C6): a hosted job cannot rewrite a commit. The pull-request gate replays it as
# scripts/format-verify.sh. A staged file that also has unstaged changes is refused, because restaging it would fold
# those hunks into the commit.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

command -v stylua > /dev/null 2>&1 || {
  echo "format-staged: stylua is not on PATH; run scripts/bootstrap.sh" >&2
  exit 127
}

list="$(mktemp "${TMPDIR:-/var/tmp}/format-staged.XXXXXX")"
trap 'rm -f "$list"' EXIT
git diff --cached --name-only -z --diff-filter=ACMR -- '*.lua' > "$list"
mapfile -d '' -t staged < "$list"
((${#staged[@]} > 0)) || exit 0

refused=0
for path in "${staged[@]}"; do
  status=0
  git diff --quiet -- "$path" || status=$?
  if ((status != 0)); then
    echo "format-staged: refusing to rewrite $path: it has unstaged changes. Stage or stash them, then commit again." >&2
    refused=1
  fi
done
((refused == 0)) || exit 1

for path in "${staged[@]}"; do
  stylua -- "$path"
done
git add -- "${staged[@]}"
echo "format-staged: formatted and restaged ${#staged[@]} Lua file(s)"
