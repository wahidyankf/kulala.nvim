#!/usr/bin/env bash
# Fixture tests for scripts/typecheck.sh (contract C6, C8): the gate passes when both projects type-check, fails when
# either project reports an error, and exits 127 naming the bootstrap when a project's tsc is missing. Stub tsc binaries
# stand in for the pinned TypeScript and fail on the project named by STUB_FAIL. TYPECHECK_SCRIPT, when set, is the script
# under test.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="${TYPECHECK_SCRIPT:-$here/typecheck.sh}"
LIB_DIR=lua/kulala/parser/scripts/engines/javascript/lib
OVL_DIR=lua/kulala/formatter/fmt-overlay
OVL_CONFIG=$OVL_DIR/tsconfig.typecheck.json
real_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/typecheck-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0
# A hook may export these, and they would point git at another repository.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE STUB_FAIL
# The fixture is a repository of its own: the ceiling keeps git from finding an outer one, and no user or system git
# configuration reaches it.
export GIT_CEILING_DIRECTORIES="$work"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null

# fixture: a temporary git repository with the two tsconfig files and a stub tsc in each project's node_modules.
REPO="$work/repo"
mkdir -p "$REPO/docs" "$REPO/node_modules/.bin" "$REPO/docs/node_modules/.bin" "$REPO/$LIB_DIR" "$REPO/$OVL_DIR/node_modules/.bin"
printf '{}\n' > "$REPO/tsconfig.json"
printf '{}\n' > "$REPO/docs/tsconfig.json"
printf '{}\n' > "$REPO/$LIB_DIR/tsconfig.json"
printf '{}\n' > "$REPO/$OVL_DIR/tsconfig.json"
printf '{}\n' > "$REPO/$OVL_CONFIG"
for bin in "$REPO/node_modules/.bin/tsc" "$REPO/docs/node_modules/.bin/tsc" "$REPO/$OVL_DIR/node_modules/.bin/tsc"; do
  cat > "$bin" << 'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
if [[ "$2" == "${STUB_FAIL:-}" ]]; then
  echo "stub tsc: error TS0000 in $2" >&2
  exit 2
fi
exit 0
STUB
  chmod 755 "$bin"
done
git init -q "$REPO" || {
  echo "FAIL fixture: git init failed" >&2
  exit 1
}
git -C "$REPO" add -- tsconfig.json docs/tsconfig.json "$LIB_DIR/tsconfig.json" "$OVL_DIR/tsconfig.json" || {
  echo "FAIL fixture: git add failed" >&2
  exit 1
}
# The fixture must be the top level of its own repository, not a directory inside another one.
top="$(git -C "$REPO" rev-parse --show-toplevel 2> /dev/null)" || top=""
if [[ $top != "$(cd "$REPO" && pwd -P)" ]]; then
  echo "FAIL fixture: $REPO is not the top level of its own repository" >&2
  exit 1
fi

# check LABEL WANT_EXIT WANT_TEXT [VAR=VALUE...]: runs the checker in REPO. The exit status must match, and WANT_TEXT,
# when not empty, must appear in its output.
check() {
  local label=$1 want_exit=$2 want_text=$3 out got
  shift 3
  cases=$((cases + 1))
  rm -f "$work/stub.log"
  out="$(cd "$REPO" && env STUB_LOG="$work/stub.log" "$@" bash "$checker" 2>&1)"
  got=$?
  if [[ $got -ne $want_exit ]]; then
    failures=$((failures + 1))
    printf 'FAIL %s: exit %d, want %d (%s)\n' "$label" "$got" "$want_exit" "$out"
  elif [[ -n $want_text && $out != *"$want_text"* ]]; then
    failures=$((failures + 1))
    printf 'FAIL %s: output lacks %s (%s)\n' "$label" "$want_text" "$out"
  else
    printf 'ok %s\n' "$label"
  fi
}

check "both projects type-check" 0 "tsc passes for docs/tsconfig.json" STUB_FAIL=none
check "a root type error fails the gate with the tsc status" 2 "error TS0000" STUB_FAIL=./tsconfig.json
check "a docs type error fails the gate with the tsc status" 2 "error TS0000" STUB_FAIL=docs/tsconfig.json
check "the engine library type-checks with the root tsc" 0 "tsc passes for $LIB_DIR/tsconfig.json" STUB_FAIL=none
check "an engine library type error fails the gate" 2 "error TS0000" STUB_FAIL="$LIB_DIR/tsconfig.json"
check "the converter overlay type-checks" 0 "tsc passes for $OVL_CONFIG" STUB_FAIL=none
check "a converter overlay type error fails the gate" 2 "error TS0000" STUB_FAIL="$OVL_CONFIG"

# Every project is checked: the stub log names the root, the docs, and the engine library configuration.
cases=$((cases + 1))
(cd "$REPO" && env STUB_LOG="$work/stub.log" STUB_FAIL=none bash "$checker" > /dev/null 2>&1)
if grep -q -- '-p ./tsconfig.json' "$work/stub.log" 2> /dev/null && grep -q -- '-p docs/tsconfig.json' "$work/stub.log" 2> /dev/null && grep -q -- "-p $LIB_DIR/tsconfig.json" "$work/stub.log" 2> /dev/null && grep -q -- "-p $OVL_CONFIG" "$work/stub.log" 2> /dev/null; then
  printf 'ok every project is checked\n'
else
  failures=$((failures + 1))
  printf 'FAIL every project is checked (%s)\n' "$(cat "$work/stub.log" 2> /dev/null)"
fi

# The converter overlay's own typecheck configuration enforces the strict options that the TypeScript standard requires,
# on the overlay files this repository owns. The build configuration is not used for this, because it also compiles the
# upstream sources, which do not meet them.
cases=$((cases + 1))
if missing="$(node -e '
  const fs = require("node:fs");
  const config = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  const required = ["noUncheckedIndexedAccess", "noImplicitReturns", "noFallthroughCasesInSwitch", "noUnusedLocals", "noUnusedParameters"];
  const options = config.compilerOptions ?? {};
  console.log(required.filter((name) => options[name] !== true).join(" "));
' "$real_root/$OVL_CONFIG")" && [[ -z $missing ]]; then
  printf 'ok the converter overlay typecheck enforces the strict options\n'
else
  failures=$((failures + 1))
  printf 'FAIL the converter overlay typecheck lacks strict options: %s\n' "$missing"
fi

# A missing tsc: the gate names the bootstrap and exits 127.
rm -f "$REPO/docs/node_modules/.bin/tsc"
check "a missing tsc exits 127 and names the bootstrap" 127 "run scripts/bootstrap.sh" STUB_FAIL=none

if ((failures > 0)); then
  printf 'typecheck.test: %d of %d case(s) failed\n' "$failures" "$cases"
  exit 1
fi
printf 'typecheck.test: %d case(s) passed\n' "$cases"
