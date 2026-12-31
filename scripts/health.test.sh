#!/usr/bin/env bash
# Self-test for scripts/health.sh. It proves two things. Every tool health.sh requires is linked into .tests/tools/bin
# by scripts/bootstrap.sh or by a scripts/bootstrap-*.sh that bootstrap.sh sources. And health.sh exits non-zero, naming
# the tool, when one is missing, and zero when all are present. The runtime cases run a disposable copy of health.sh in
# a scratch directory under TMPDIR (default /var/tmp), with stub tools, so .tests/ is never touched.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
health="$here/health.sh"
bootstrap="$here/bootstrap.sh"
scratch="$(mktemp -d "${TMPDIR:-/var/tmp}/health-test.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
# A hook may export these, and they would point git at another repository.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE

failures=0
cases=0

# finish NAME PROBLEMS: counts one case and prints its verdict; PROBLEMS, when not empty, says what failed.
finish() {
  cases=$((cases + 1))
  if [[ -z $2 ]]; then
    echo "ok   $1"
  else
    failures=$((failures + 1))
    echo "FAIL $1:$2"
  fi
}

# The tools health.sh requires: the words of its one tool loop.
required="$(sed -n 's/^for tool in \(.*\); do$/\1/p' "$health")"
read -ra tools <<< "$required"
if ((${#tools[@]} == 0)); then
  echo "FAIL health.sh has no 'for tool in' loop to read the required tools from"
  echo "health.test: 1 case(s), 1 failure(s)"
  exit 1
fi

# The files that link tools into .tests/tools/bin: bootstrap.sh and each bootstrap-*.sh that it sources.
linkers=("$bootstrap")
while IFS= read -r name; do
  linkers+=("$here/$name")
done < <(sed -n 's/^\. .*\(bootstrap-[a-z-]*\.sh\).*/\1/p' "$bootstrap")

# linked_by_bootstrap TOOL: a link or write_if_changed call on a line with "$BIN/TOOL", or a tool loop whose own
# list names TOOL and whose body links "$BIN/$tool".
linked_by_bootstrap() {
  local tool=$1 f
  for f in "${linkers[@]}"; do
    [[ -f $f ]] || continue
    if grep -F -- "\"\$BIN/$tool\"" "$f" | grep -Eq 'link |write_if_changed '; then return 0; fi
    if awk -v t="$tool" '
      /^for tool in / { header = $0; inloop = 1; body = ""; next }
      inloop && /^done/ {
        inloop = 0
        if (header ~ ("[ ;]" t "[ ;]") && index(body, "link ") && index(body, "\"$BIN/$tool\"")) found = 1
      }
      inloop { body = body $0 "\n" }
      END { exit found ? 0 : 1 }' "$f"; then return 0; fi
  done
  return 1
}

for tool in "${tools[@]}"; do
  problems=""
  linked_by_bootstrap "$tool" || problems=" bootstrap never links $tool into .tests/tools/bin;"
  finish "bootstrap links $tool into the tool bin" "$problems"
done

# stub_tool DIR TOOL: an executable stub that exits 0, in the fixture's tool bin.
stub_tool() {
  printf '#!/usr/bin/env bash\nexit 0\n' > "$1/.tests/tools/bin/$2"
  chmod 755 "$1/.tests/tools/bin/$2"
}

# make_fixture DIR: a git checkout with a copy of health.sh, the hooks path, the hook files, and a stub for each required tool.
make_fixture() {
  local dir=$1 tool hook
  mkdir -p "$dir/scripts" "$dir/.githooks" "$dir/.tests/tools/bin"
  cp "$health" "$dir/scripts/health.sh"
  for hook in pre-commit commit-msg pre-push; do
    printf '#!/usr/bin/env bash\n' > "$dir/.githooks/$hook"
    chmod 755 "$dir/.githooks/$hook"
  done
  for tool in "${tools[@]}"; do stub_tool "$dir" "$tool"; done
  git init --quiet "$dir"
  git -C "$dir" config core.hooksPath .githooks
}

# run_health DIR: runs the fixture's health.sh. Sets RC to its exit status and OUT to its output.
run_health() {
  RC=0
  OUT="$(bash "$1/scripts/health.sh" 2>&1)" || RC=$?
}

fixture="$scratch/full"
make_fixture "$fixture"
run_health "$fixture"
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
[[ $OUT == *"health: ok"* ]] || problems+=" no ok line in the output;"
finish "health.sh exits zero when every required tool is present" "$problems"

for tool in "${tools[@]}"; do
  rm -f "$fixture/.tests/tools/bin/$tool"
  run_health "$fixture"
  problems=""
  ((RC != 0)) || problems+=" exit 0 with $tool missing, want non-zero;"
  [[ $OUT == *"bin: $tool ("* ]] || problems+=" output does not name $tool: ${OUT//$'\n'/ };"
  finish "health.sh exits non-zero and names $tool when it is missing" "$problems"
  stub_tool "$fixture" "$tool"
done

echo "health.test: $cases case(s), $failures failure(s)"
((failures == 0))
