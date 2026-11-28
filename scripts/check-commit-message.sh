#!/usr/bin/env bash
# Commit-message format lint (contract C10): a Conventional Commits header, one blank line after it, and no line longer
# than 100 characters. Lines starting with '#' are Git's comments and are ignored. Pure bash, so the commit-msg hook and
# the pull-request range check (scripts/check-commit-range.sh) apply one rule.
# Usage: check-commit-message.sh MESSAGE_FILE. Exit: 0 clean, 1 a finding, 2 usage error.
set -uo pipefail
export LC_ALL=C.UTF-8

LIMIT=100
TYPES="feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert"
HEADER_RE="^(${TYPES})(\([^()[:space:]]+\))?!?: [^[:space:]].*$"

msg=${1:-}
[[ -n $msg && -r $msg ]] || {
  echo "usage: check-commit-message.sh MESSAGE_FILE" >&2
  exit 2
}

findings=0
report() {
  printf 'commit-message: line %s: %s\n' "$1" "$2"
  findings=$((findings + 1))
}

state=header
nl=0
while IFS= read -r line || [[ -n $line ]]; do
  nl=$((nl + 1))
  [[ $line == '#'* ]] && continue
  case "$state" in
  header)
    [[ -z $line ]] && continue
    state=after-header
    if ((${#line} > LIMIT)); then
      report "$nl" "the header is ${#line} characters; the limit is $LIMIT"
    fi
    if [[ ! $line =~ $HEADER_RE ]]; then
      report "$nl" "the header must read '<type>(<scope>)?!?: <subject>', with a type of: ${TYPES//|/, }"
    fi
    ;;
  after-header)
    state=body
    [[ -z $line ]] || report "$nl" "line $nl must be blank: the header is followed by one blank line"
    ;;
  body)
    if ((${#line} > LIMIT)); then
      report "$nl" "the line is ${#line} characters; the limit is $LIMIT"
    fi
    ;;
  esac
done < "$msg"

if [[ $state == header ]]; then
  report 1 "the message has no header line"
fi
((findings == 0)) || exit 1
exit 0
