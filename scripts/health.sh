#!/usr/bin/env bash
# Hook health (contract C3). Exits non-zero while the hooks path, a hook file, or a pinned tool is missing, and prints
# one line per finding. Exit 0 means every check passed. Run scripts/bootstrap.sh to repair each finding.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
status=0
finding() {
  printf 'health: %s\n' "$*"
  status=1
}

hooks_path="$(git -C "$ROOT" config --get core.hooksPath 2> /dev/null || true)"
if [[ $hooks_path != ".githooks" ]]; then
  finding "core.hooksPath is '${hooks_path:-unset}', expected '.githooks' (run scripts/bootstrap.sh)"
fi

for hook in pre-commit commit-msg pre-push; do
  path="$ROOT/.githooks/$hook"
  if [[ ! -f $path ]]; then
    finding "hook file missing: .githooks/$hook"
  elif [[ ! -x $path ]]; then
    finding "hook file not executable: .githooks/$hook"
  fi
done

# The tools the gates run, as bootstrap.sh links them into .tests/tools/bin.
for tool in busted luacheck lua luarocks stylua prettier jq xmllint yamllint npm vale oxlint oxfmt tsgolint; do
  if [[ ! -x "$ROOT/.tests/tools/bin/$tool" ]]; then
    finding "pinned tool missing from .tests/tools/bin: $tool (run scripts/bootstrap.sh)"
  fi
done

if ((status == 0)); then
  echo "health: ok: hooks path, hook files, and pinned tools are in place"
fi
exit "$status"
