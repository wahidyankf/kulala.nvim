#!/usr/bin/env bash
# Regression test for the Git Fixture Isolation standard. scripts/health.test.sh and
# scripts/protected-paths-ignore.test.sh build git fixtures. With git init refused, each must exit non-zero and must
# leave the repository that encloses its fixtures unchanged: its .git/config and its file list. This test makes that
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

# snapshot PREFIX: keeps the enclosing config bytes and every path under the enclosing root.
snapshot() {
  cp -- "$enc/.git/config" "$1.config"
  find "$enc" | LC_ALL=C sort > "$1.files"
}

# run_case NAME SCRIPT: runs SCRIPT with git init refused and TMPDIR inside the enclosing repository.
run_case() {
  local name=$1 script=$2 rc=0 problems="" delta=""
  snapshot "$base/$name.before"
  env REAL_GIT="$real_git" PATH="$base/shim:$PATH" TMPDIR="$enc/tmp" \
    bash "$script" > "$base/$name.log" 2>&1 || rc=$?
  if ((rc == 0)); then
    problems+=" exit 0 with git init refused, want non-zero;"
  fi
  if ! cmp -s -- "$base/$name.before.config" "$enc/.git/config"; then
    delta=$(diff -- "$base/$name.before.config" "$enc/.git/config" || true)
    problems+=" the enclosing .git/config changed:${delta//$'\n'/ };"
  fi
  find "$enc" | LC_ALL=C sort > "$base/$name.after.files"
  if ! cmp -s -- "$base/$name.before.files" "$base/$name.after.files"; then
    delta=$(diff -- "$base/$name.before.files" "$base/$name.after.files" || true)
    problems+=" the enclosing file list changed:${delta//$'\n'/ };"
  fi
  if [[ -z $problems ]]; then
    printf 'ok   %s\n' "$name"
  else
    printf 'FAIL %s:%s\n' "$name" "$problems"
    failures=$((failures + 1))
  fi
}

run_case health.test "$root/scripts/health.test.sh"
run_case protected-paths-ignore.test "$root/scripts/protected-paths-ignore.test.sh"

if ((failures > 0)); then
  printf 'git-fixture-isolation test: %s failure(s)\n' "$failures" >&2
  exit 1
fi
printf 'git-fixture-isolation test: all cases pass\n'
