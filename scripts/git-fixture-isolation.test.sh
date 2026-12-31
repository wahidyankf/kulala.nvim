#!/usr/bin/env bash
# Regression test for the Git Fixture Isolation standard. scripts/health.test.sh and
# scripts/protected-paths-ignore.test.sh build git fixtures. With git init refused, each must exit non-zero and must
# leave the repository that encloses its fixtures unchanged: its .git/config, index, file list, and tracked file
# contents. This test makes that
# enclosing repository itself, with TMPDIR inside it, and applies the six isolation layers to it. Everything is written
# under a throwaway root; the checkout is not.
set -euo pipefail

while IFS= read -r name; do
  unset "$name"
done < <(git rev-parse --local-env-vars)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1

here=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
root=$(CDPATH='' cd -- "$here/.." && pwd -P)
real_git=$(command -v git)
base=$(mktemp -d "${TMPDIR:-/var/tmp}/git-fixture-isolation.XXXXXX")
base=$(CDPATH='' cd -- "$base" && pwd -P)
trap 'rm -rf -- "$base"' EXIT HUP INT TERM
# Layer 1: git discovery stops at the throwaway root.
export GIT_CEILING_DIRECTORIES="$base"

enc="$base/enclosing"
failures=0

# Layer 2 and 3: every git call names the enclosing repository's .git and ignores host configuration.
enc_git() {
  GIT_DIR="$enc/.git" "$real_git" -C "$enc" "$@"
}

# Layer 4: before a write, git must find the enclosing repository as its own top level.
guard() {
  local top want
  top=$(enc_git rev-parse --show-toplevel) || {
    printf 'guard: %s is not a repository\n' "$enc" >&2
    exit 1
  }
  top=$(CDPATH='' cd -- "$top" && pwd -P)
  want=$(CDPATH='' cd -- "$enc" && pwd -P)
  if [[ $top != "$want" ]]; then
    printf 'guard: git finds %s, not the enclosing repository %s\n' "$top" "$want" >&2
    exit 1
  fi
}

# Layer 5: a failed setup stops the test; it is never read as success.
mkdir -p "$enc/tmp"
enc_git init -q || {
  echo "setup: could not initialize the enclosing repository" >&2
  exit 1
}
printf 'tracked\n' > "$enc/tracked.txt"
guard
enc_git add -- tracked.txt || {
  echo "setup: could not stage tracked.txt" >&2
  exit 1
}

# A git on PATH that refuses only `git init`, wherever it appears (`git -C DIR init` included), so each fixture is left
# without a repository of its own. Every other call runs the real git.
mkdir -p "$base/shim"
cat > "$base/shim/git" <<'SHIM'
#!/usr/bin/env bash
for arg in "$@"; do
  if [[ $arg == init ]]; then
    echo "shim: git init refused" >&2
    exit 1
  fi
done
exec "$REAL_GIT" "$@"
SHIM
chmod 755 "$base/shim/git"

# snapshot PREFIX: keeps the enclosing config and index bytes, every path under the enclosing root, and the bytes of
# each tracked file, so a write to any of them shows as a change.
snapshot() {
  cp -- "$enc/.git/config" "$1.config"
  cp -- "$enc/.git/index" "$1.index"
  find "$enc" | LC_ALL=C sort > "$1.files"
  rm -rf -- "$1.content"
  mkdir -p -- "$1.content"
  while IFS= read -r -d '' path; do
    if [[ -f $enc/$path ]]; then
      mkdir -p -- "$1.content/$(dirname -- "$path")"
      cp -- "$enc/$path" "$1.content/$path"
    fi
  done < <(enc_git ls-files -z)
}

# compare NAME: appends to problems what changed in the enclosing repository since NAME.before was taken.
compare() {
  local name=$1 delta="" after="$base/$1.after"
  snapshot "$after"
  if ! cmp -s -- "$base/$name.before.config" "$after.config"; then
    delta=$(diff -- "$base/$name.before.config" "$after.config" || true)
    problems+=" the enclosing .git/config changed:${delta//$'\n'/ };"
  fi
  if ! cmp -s -- "$base/$name.before.index" "$after.index"; then
    problems+=" the enclosing .git/index changed;"
  fi
  if ! cmp -s -- "$base/$name.before.files" "$after.files"; then
    delta=$(diff -- "$base/$name.before.files" "$after.files" || true)
    problems+=" the enclosing file list changed:${delta//$'\n'/ };"
  fi
  if ! diff -r -- "$base/$name.before.content" "$after.content" > /dev/null; then
    delta=$(diff -r -- "$base/$name.before.content" "$after.content" || true)
    problems+=" tracked file contents changed:${delta//$'\n'/ };"
  fi
}

# run_case NAME SCRIPT: runs SCRIPT with git init refused and TMPDIR inside the enclosing repository.
run_case() {
  local name=$1 script=$2 rc=0 problems=""
  snapshot "$base/$name.before"
  env REAL_GIT="$real_git" PATH="$base/shim:$PATH" TMPDIR="$enc/tmp" \
    bash "$script" > "$base/$name.log" 2>&1 || rc=$?
  if ((rc == 0)); then
    problems+=" exit 0 with git init refused, want non-zero;"
  fi
  compare "$name"
  if [[ -z $problems ]]; then
    printf 'ok   %s\n' "$name"
  else
    printf 'FAIL %s:%s\n' "$name" "$problems"
    failures=$((failures + 1))
  fi
}

# escape_case NAME SCRIPT: runs SCRIPT, which writes to the enclosing repository on purpose. The case passes only when
# the comparison reports that write.
escape_case() {
  local name=$1 script=$2 problems=""
  snapshot "$base/$name.before"
  env REAL_GIT="$real_git" bash "$script" > "$base/$name.log" 2>&1 || true
  compare "$name"
  if [[ -n $problems ]]; then
    printf 'ok   %s: the write was reported\n' "$name"
  else
    printf 'FAIL %s: the write to the enclosing repository went unreported\n' "$name"
    failures=$((failures + 1))
  fi
}

run_case health.test "$root/scripts/health.test.sh"
run_case protected-paths-ignore.test "$root/scripts/protected-paths-ignore.test.sh"

# The escapes: writes that leave the enclosing config and file list alone. The index escape runs first, while the
# tracked content is unchanged, so it writes no object and changes only the index. Each script lies outside the
# enclosing repository.
mkdir -p "$base/escape"
cat > "$base/escape/content.sh" <<ESCAPE
#!/usr/bin/env bash
printf 'changed\n' >> "$enc/tracked.txt"
ESCAPE
cat > "$base/escape/index.sh" <<ESCAPE
#!/usr/bin/env bash
"$real_git" -C "$enc" update-index --chmod=+x -- tracked.txt
ESCAPE
escape_case escape-index "$base/escape/index.sh"
escape_case escape-content "$base/escape/content.sh"

if ((failures > 0)); then
  printf 'git-fixture-isolation test: %s failure(s)\n' "$failures" >&2
  exit 1
fi
printf 'git-fixture-isolation test: all cases pass\n'
