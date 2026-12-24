#!/usr/bin/env bash
# Fixture tests for scripts/fmt-overlay-test.sh: the gate passes when the overlay manifest, the pinned fmt commit and the
# submodule commit that the index records all agree; it fails when vendor_commit names another commit than either, and
# when an overlay file differs from its digest. FMT_OVERLAY_ROOT is the repository root that the script checks.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="${FMT_OVERLAY_TEST_SCRIPT:-$here/fmt-overlay-test.sh}"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/fmt-overlay-test-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0
# A hook may export these, and they would point git at another repository.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
# The fixture is a repository of its own, isolated as the Git Fixture Isolation standard requires: the ceiling stops git's
# upward search at the canonical temporary root, GIT_DIR names the fixture's own repository on every git call, and each
# write first checks that git finds the fixture as its top level.
work_root="$(CDPATH='' cd -- "$work" && pwd -P)"
export GIT_CEILING_DIRECTORIES="$work_root"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null

COMMIT_A=304929661c3aa218f1903376c6db5153b4ee443f
COMMIT_B=1111111111111111111111111111111111111111

# git_fixture ROOT ARGS...: git on the fixture repository only.
git_fixture() {
  local root=$1
  shift
  GIT_DIR="$root/.git" git -C "$root" "$@"
}

# fixture ROOT VENDOR PINNED RECORDED: a fixture repository with an overlay manifest of one file, the pins, and a
# submodule entry that records the RECORDED commit.
fixture() {
  local root=$1 vendor=$2 pinned=$3 recorded=$4 overlay top want digest
  overlay="$root/lua/kulala/formatter/fmt-overlay"
  rm -rf -- "$root"
  mkdir -p "$overlay" "$root/scripts"
  git -C "$root" init -q || return 1
  top="$(git -C "$root" rev-parse --show-toplevel)" || return 1
  want="$(CDPATH='' cd -- "$root" && pwd -P)"
  if [[ "$(CDPATH='' cd -- "$top" && pwd -P)" != "$want" ]]; then
    echo "fixture guard: $root is not the top level of its own repository" >&2
    return 1
  fi
  printf 'overlay package\n' > "$overlay/package.json"
  digest="$(shasum -a 256 "$overlay/package.json" | cut -d' ' -f1)"
  printf '{\n  "vendor_commit": "%s",\n  "files": {\n    "package.json": "%s"\n  }\n}\n' "$vendor" "$digest" > "$overlay/manifest.json"
  printf 'KULALA_FMT_COMMIT=%s\n' "$pinned" > "$root/scripts/tool-pins.conf"
  git_fixture "$root" update-index --add --cacheinfo "160000,$recorded,fmt"
}

# check LABEL ROOT WANT_EXIT WANT_TEXT: runs the checker on the fixture. The exit status must match, and WANT_TEXT must
# appear in its output.
check() {
  local label=$1 root=$2 want_exit=$3 want_text=$4 out got
  cases=$((cases + 1))
  out="$(FMT_OVERLAY_ROOT="$root" bash "$checker" 2>&1)"
  got=$?
  if [[ $got -ne $want_exit ]]; then
    failures=$((failures + 1))
    printf 'FAIL %s: exit %d, want %d (%s)\n' "$label" "$got" "$want_exit" "$out"
  elif [[ $out != *"$want_text"* ]]; then
    failures=$((failures + 1))
    printf 'FAIL %s: output lacks %s (%s)\n' "$label" "$want_text" "$out"
  else
    printf 'ok %s\n' "$label"
  fi
}

fixture "$work/agree" "$COMMIT_A" "$COMMIT_A" "$COMMIT_A" || { echo "FAIL fixture: agree" >&2; exit 1; }
check "the manifest, the pin and the submodule agree" "$work/agree" 0 "1 overlay file(s) match manifest.json"

fixture "$work/pin" "$COMMIT_B" "$COMMIT_A" "$COMMIT_A" || { echo "FAIL fixture: pin" >&2; exit 1; }
check "a vendor_commit that differs from the pinned commit fails" "$work/pin" 1 "vendor_commit"

fixture "$work/gitlink" "$COMMIT_A" "$COMMIT_A" "$COMMIT_B" || { echo "FAIL fixture: gitlink" >&2; exit 1; }
check "a vendor_commit that differs from the submodule commit fails" "$work/gitlink" 1 "vendor_commit"

fixture "$work/digest" "$COMMIT_A" "$COMMIT_A" "$COMMIT_A" || { echo "FAIL fixture: digest" >&2; exit 1; }
printf 'edited\n' > "$work/digest/lua/kulala/formatter/fmt-overlay/package.json"
check "an overlay file that differs from its digest fails" "$work/digest" 1 "does not match manifest.json"

if ((failures > 0)); then
  printf 'fmt-overlay-test test: %s of %s case(s) failed\n' "$failures" "$cases" >&2
  exit 1
fi
printf 'fmt-overlay-test test: %s case(s) passed\n' "$cases"
