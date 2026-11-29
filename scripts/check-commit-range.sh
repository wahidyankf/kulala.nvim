#!/usr/bin/env bash
# Commit-message lint over a range (contract C10, the pull-request copy of the commit-msg hook). Every non-merge commit
# in BASE..HEAD is checked by scripts/check-commit-message.sh, one commit at a time.
# Usage: check-commit-range.sh [BASE [HEAD]]. BASE defaults to origin/main when it exists, else main (a repository
# with no remote lands from its local main). HEAD defaults to HEAD. Exit: 0 clean, 1 a finding, 2 usage or setup error.
set -uo pipefail
export LC_ALL=C.UTF-8

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ $# -le 2 ]] || {
  echo "usage: check-commit-range.sh [BASE [HEAD]]" >&2
  exit 2
}

base="${1:-}"
if [[ -z $base ]]; then
  if git rev-parse --verify --quiet origin/main > /dev/null; then
    base=origin/main
  elif git rev-parse --verify --quiet main > /dev/null; then
    base=main
  else
    echo "check-commit-range: no base: neither origin/main nor main exists" >&2
    exit 2
  fi
fi
head="${2:-HEAD}"

base_sha="$(git rev-parse --verify --quiet "${base}^{commit}")" || {
  echo "check-commit-range: base '$base' is not a commit" >&2
  exit 2
}
head_sha="$(git rev-parse --verify --quiet "${head}^{commit}")" || {
  echo "check-commit-range: head '$head' is not a commit" >&2
  exit 2
}

shas="$(git rev-list --no-merges --reverse "${base_sha}..${head_sha}")" || {
  echo "check-commit-range: cannot list $base..$head" >&2
  exit 2
}

scratch="$(mktemp -d "${TMPDIR:-/var/tmp}/commit-range.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
status=0
count=0
while IFS= read -r sha; do
  [[ -n $sha ]] || continue
  count=$((count + 1))
  git log -1 --format=%B "$sha" > "$scratch/message"
  if ! bash "$here/check-commit-message.sh" "$scratch/message"; then
    echo "check-commit-range: commit ${sha:0:12} does not pass"
    status=1
  fi
done <<< "$shas"
echo "check-commit-range: $count commit(s) in $base..$head checked"
exit "$status"
