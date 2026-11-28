#!/usr/bin/env bash
# Red and green cases for scripts/check-commit-message.sh. Each case writes its message to a scratch file under
# TMPDIR (default /var/tmp) and removes it on exit.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
lint="$here/check-commit-message.sh"
scratch="$(mktemp -d "${TMPDIR:-/var/tmp}/commit-message-test.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

failures=0
cases=0

# check NAME pass|fail TEXT: TEXT goes through printf %b, so \n is a newline.
check() {
  local name=$1 want=$2 text=$3 file="$scratch/message-$cases" rc=0
  cases=$((cases + 1))
  printf '%b' "$text" > "$file"
  bash "$lint" "$file" > "$scratch/out" 2>&1 || rc=$?
  if [[ $want == pass ]] && ((rc == 0)); then
    echo "ok   $name"
  elif [[ $want == fail ]] && ((rc == 1)); then
    echo "ok   $name"
  else
    echo "FAIL $name: wanted $want, got exit $rc"
    cat "$scratch/out"
    failures=$((failures + 1))
  fi
}

printf -v ninety_four '%*s' 94 ''
ninety_four=${ninety_four// /a}
printf -v hundred '%*s' 100 ''
hundred=${hundred// /a}

# Green: each message is clean.
check "feat header" pass 'feat: add the runner\n'
check "breaking scope" pass 'fix(runner)!: change the exit status\n\nBody explains why.\n'
check "docs with body" pass 'docs: describe the gates\n\n- one line\n'
check "ci with slash scope" pass 'ci(github/actions): pin the runner\n'
check "revert type" pass 'revert: undo the change\n'
check "header at the 100 limit" pass "feat: $ninety_four\\n"
check "body line at the 100 limit" pass "feat: x\\n\\n$hundred\\n"
check "git comment lines ignored" pass '# Please enter the message\nfeat: x\n# more\n\nbody\n'

# Red: each message gets a finding.
check "empty message" fail ''
check "unknown type" fail 'wip: x\n'
check "missing colon" fail 'feat add x\n'
check "empty subject" fail 'feat: \n'
check "capitalised type" fail 'Feat: x\n'
check "header over the limit" fail "feat: $ninety_four"x"\n"
check "no blank line after header" fail 'feat: x\nbody\n'
check "body line over the limit" fail "feat: x\\n\\n${hundred}x\\n"
check "unclosed scope" fail 'feat(x: y\n'
check "empty scope" fail 'feat(): x\n'

bash "$lint" > /dev/null 2>&1
usage_rc=$?
if ((usage_rc == 2)); then
  echo "ok   no argument is a usage error"
else
  echo "FAIL no argument: wanted exit 2, got $usage_rc"
  failures=$((failures + 1))
fi

echo "check-commit-message.test: $cases case(s), $failures failure(s)"
((failures == 0))
