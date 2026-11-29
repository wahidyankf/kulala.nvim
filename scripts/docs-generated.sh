#!/usr/bin/env bash
# pull-request docs-generated: regenerates the help in a scratch copy of the tracked files and fails when the result
# differs from the committed doc/*.txt. It never writes to the working tree. The default generator is
# bash scripts/vimdocs.sh with GITHUB_ACTIONS=true, which skips the helptags step; it needs pandoc and lua5.4.
# DOCS_GENERATOR replaces the generator (the self-test uses a stub), and DOCS_ROOT replaces the repository root.
# Exit: 0 clean, 1 findings (one name per finding, never contents), 2 the generator failed or a tool is missing.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${DOCS_ROOT:-$(cd "$here/.." && pwd)}"
generator="${DOCS_GENERATOR:-}"

if [[ -z $generator ]]; then
  generator="bash scripts/vimdocs.sh"
  # The pinned tools first, as scripts/run.sh does. Their lua is Lua 5.1, so the generator gets lua5.4 below.
  export PATH="$ROOT/.tests/tools/bin:$PATH"
  command -v pandoc > /dev/null 2>&1 || {
    echo "docs-generated: pandoc is not on PATH; run bash scripts/install-pandoc.sh" >&2
    exit 2
  }
  lua_bin="$(command -v lua5.4 2> /dev/null || true)"
  [[ -n $lua_bin ]] || {
    echo "docs-generated: lua5.4 is not on PATH; install it (apt-get install lua5.4)" >&2
    exit 2
  }
fi

scratch="$(mktemp -d "${TMPDIR:-/var/tmp}/docs-generated.XXXXXX")" || exit 2
trap 'rm -rf "$scratch"' EXIT
src="$scratch/src"
mkdir -p "$src/doc" "$scratch/bin"
if [[ -n ${lua_bin:-} ]]; then
  ln -s "$lua_bin" "$scratch/bin/lua"
  export PATH="$scratch/bin:$PATH"
fi

# The tracked files of the working tree, minus doc/*.txt: the committed help is compared, never copied, so a file the
# generator no longer writes cannot survive in the scratch copy. A tracked doc/*.txt counts as committed only while it
# is still in the working tree, so deleting an orphan from the tree is a change the gate accepts.
list="$scratch/tracked.list"
git -C "$ROOT" ls-files -z > "$list" || {
  echo "docs-generated: git ls-files failed in $ROOT" >&2
  exit 2
}
mapfile -d '' -t tracked < "$list"
copy=() committed=()
for path in "${tracked[@]}"; do
  case $path in
  doc/*.txt) [[ -f $ROOT/$path ]] && committed+=("$path") ;;
  *) [[ -f $ROOT/$path ]] && copy+=("$path") ;;
  esac
done
if ((${#copy[@]} > 0)); then
  (cd "$ROOT" && cp --parents -t "$src" -- "${copy[@]}") || {
    echo "docs-generated: copying the tracked files failed" >&2
    exit 2
  }
fi

rc=0
(cd "$src" && GITHUB_ACTIONS=true bash -c "$generator") > "$scratch/generator.log" 2>&1 || rc=$?
if ((rc != 0)); then
  echo "docs-generated: the generator failed (exit $rc); its last lines follow" >&2
  tail -n 20 "$scratch/generator.log" | sed 's/^/  | /' >&2
  exit 2
fi

shopt -s nullglob
generated=("$src"/doc/*.txt)
if ((${#generated[@]} == 0)); then
  echo "docs-generated: the generator wrote no doc/*.txt" >&2
  exit 2
fi

# Each difference is one line of the form 'doc/NAME.txt: REASON'. The lines are sorted before they are printed.
declare -A produced=() is_committed=()
for path in "${committed[@]}"; do is_committed[$path]=1; done
findings=()
for file in "${generated[@]}"; do
  name="doc/${file##*/}"
  produced[$name]=1
  if [[ -z ${is_committed[$name]:-} ]]; then
    findings+=("$name: generated but not committed")
  elif ! cmp -s -- "$ROOT/$name" "$file"; then
    findings+=("$name: differs from the generated file")
  fi
done
for path in "${committed[@]}"; do
  [[ -n ${produced[$path]:-} ]] || findings+=("$path: committed but not generated")
done

if ((${#findings[@]} == 0)); then
  echo "docs-generated: clean: ${#generated[@]} generated doc file(s) match the committed doc/"
  exit 0
fi
printf '%s\n' "${findings[@]}" | LC_ALL=C sort
echo "docs-generated: ${#findings[@]} finding(s); run bash scripts/vimdocs.sh and commit doc/"
exit 1
