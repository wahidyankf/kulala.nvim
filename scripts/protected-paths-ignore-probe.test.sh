#!/usr/bin/env bash
# Regression self-test for scripts/protected-paths-ignore.test.sh. Its ripgrep probe must run the pinned rg from
# .tests/tools/bin, whatever PATH holds, and must fail when rg errors on a glob. This test copies that test, its policy,
# and the .gitignore into a scratch repository whose .tests/tools/bin/rg is a stub. The stub runs the pinned rg, except
# that the glob named in FAIL_GLOB makes it exit 2 with no output, as a ripgrep error does.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pinned_rg="$root/.tests/tools/bin/rg"
if [[ ! -x $pinned_rg ]]; then
  printf 'FAIL the pinned rg is missing at %s: run scripts/bootstrap.sh first\n' "$pinned_rg" >&2
  exit 1
fi
work="$(mktemp -d "${TMPDIR:-/var/tmp}/protected-paths-probe.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0

repo="$work/repo"
mkdir -p "$repo/scripts" "$repo/.tests/tools/bin"
cp "$root/scripts/protected-paths-ignore.test.sh" "$root/scripts/protected-paths.json" "$repo/scripts/"
cp "$root/.gitignore" "$repo/"
cat > "$repo/.tests/tools/bin/rg" <<'STUB'
#!/usr/bin/env bash
for arg in "$@"; do
  if [[ -n ${FAIL_GLOB:-} && $arg == "$FAIL_GLOB" ]]; then exit 2; fi
done
exec "$REAL_RG" "$@"
STUB
chmod 755 "$repo/.tests/tools/bin/rg"

# bare: the tools the copied test needs, and no rg. rgonly: a PATH directory whose only rg is the pinned binary.
bare="$work/bare"
rgonly="$work/rgonly"
mkdir -p "$bare" "$rgonly"
for tool in bash git dirname mktemp rm; do ln -s "$(command -v "$tool")" "$bare/$tool"; done
ln -s "$(node -p process.execPath)" "$bare/node"
ln -s "$pinned_rg" "$rgonly/rg"

# Case A: PATH holds no rg, so the probe must use the pinned rg in .tests/tools/bin.
rc_a=0
(PATH="$bare" REAL_RG="$pinned_rg" bash "$repo/scripts/protected-paths-ignore.test.sh" > "$work/a.log" 2>&1) || rc_a=$?
if ((rc_a == 0)) && grep -q 'all cases pass' "$work/a.log"; then
  printf 'ok   the probe runs the pinned rg with no rg on PATH\n'
else
  printf 'FAIL the probe does not run the pinned rg with no rg on PATH (exit %s)\n' "$rc_a"
  sed 's/^/     | /' "$work/a.log"
  failures=$((failures + 1))
fi

# Case B: PATH holds the pinned rg, so only a probe that reads the status of its search sees the error on !x.
rc_b=0
(PATH="$bare:$rgonly" REAL_RG="$pinned_rg" FAIL_GLOB='!x' \
  bash "$repo/scripts/protected-paths-ignore.test.sh" > "$work/b.log" 2>&1) || rc_b=$?
if ((rc_b != 0)); then
  printf 'ok   a ripgrep error on a glob fails the probe\n'
else
  printf 'FAIL a ripgrep error on the glob !x passed the probe\n'
  failures=$((failures + 1))
fi

if ((failures > 0)); then
  printf 'protected-paths-ignore probe test: %s failure(s)\n' "$failures" >&2
  exit 1
fi
printf 'protected-paths-ignore probe test: all cases pass\n'
