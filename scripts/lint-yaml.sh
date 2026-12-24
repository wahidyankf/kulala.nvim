#!/usr/bin/env bash
# pull-request lint-yamllint: yamllint over every tracked YAML file, with the repository's .yamllint.yaml. --strict makes
# warnings fail too. The generated pnpm lock files are excluded, as the generated JSON locks always were.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

command -v yamllint > /dev/null 2>&1 || {
  echo "lint-yaml: yamllint is not on PATH; run scripts/bootstrap.sh" >&2
  exit 127
}

list="$(mktemp "${TMPDIR:-/var/tmp}/lint-yaml.XXXXXX")"
trap 'rm -f "$list"' EXIT
git ls-files -z -- '*.yml' '*.yaml' ':!*pnpm-lock.yaml' > "$list"
mapfile -d '' -t yaml < "$list"
((${#yaml[@]} > 0)) || {
  echo "lint-yaml: no tracked YAML files"
  exit 0
}
yamllint -s -- "${yaml[@]}"
echo "lint-yaml: ${#yaml[@]} tracked YAML file(s) clean"
