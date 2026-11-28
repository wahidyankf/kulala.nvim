#!/usr/bin/env bash
# Leak scan (contract C11): runs the copied public-safety gate, scripts/public-safety/check.sh, for one surface.
#   leak-scan.sh pre-push      reads Git's pre-push ref lines on standard input; each pushed range is screened commit by
#                              commit (a new branch's range starts at its merge base with the default branch)
#   leak-scan.sh pull-request  the tree first, then the range BASE..HEAD with its messages and history
# BASE is origin/main when it exists, else main. check.sh needs commit IDs, so refs are resolved here.
set -euo pipefail
unset PUBLIC_SAFETY_MESSAGE
export TMPDIR="${TMPDIR:-/var/tmp}"

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
check="$here/public-safety/check.sh"
zeros='^0+$'

default_base() {
  if git rev-parse --verify --quiet origin/main > /dev/null; then
    echo origin/main
  elif git rev-parse --verify --quiet main > /dev/null; then
    echo main
  else
    echo "leak-scan: no base: neither origin/main nor main exists" >&2
    return 2
  fi
}

# screen SURFACE BASE HEAD: one run of the leaf over a range, or over the tree when BASE is empty.
screen() {
  if [[ -z ${2:-} ]]; then
    RHINO_GATE_SURFACE="$1" "$check"
  else
    RHINO_GATE_SURFACE="$1" PUBLIC_SAFETY_BASE="$2" PUBLIC_SAFETY_HEAD="$3" "$check"
  fi
}

scan_pre_push() {
  local local_ref local_sha remote_ref remote_sha base rc status=0 count=0
  while read -r local_ref local_sha remote_ref remote_sha; do
    count=$((count + 1))
    [[ $local_sha =~ $zeros ]] && continue
    if [[ $remote_sha =~ $zeros ]]; then
      base="$(git merge-base "$local_sha" "$(default_base)")" || {
        echo "leak-scan: no common base for $local_ref" >&2
        return 2
      }
    else
      base="$remote_sha"
    fi
    git cat-file -e "${base}^{commit}" 2> /dev/null || {
      echo "leak-scan: the base of $local_ref is not in this repository" >&2
      return 2
    }
    rc=0
    screen pre-push "$base" "$local_sha" || rc=$?
    if ((rc != 0 && status == 0)); then status=$rc; fi
  done
  if ((count == 0)); then
    echo "leak-scan: no ref updates on standard input; nothing is pushed"
  fi
  return "$status"
}

scan_pull_request() {
  local base head rc=0
  base="$(git rev-parse --verify --quiet "$(default_base)^{commit}")" || {
    echo "leak-scan: the base does not resolve to a commit" >&2
    return 2
  }
  head="$(git rev-parse --verify HEAD)"
  screen pull-request "" "" || rc=$?
  if ((rc != 0)); then return "$rc"; fi
  screen pull-request "$base" "$head"
}

case "${1:-}" in
pre-push) scan_pre_push ;;
pull-request) scan_pull_request ;;
*)
  echo "usage: leak-scan.sh pre-push | pull-request" >&2
  exit 2
  ;;
esac
