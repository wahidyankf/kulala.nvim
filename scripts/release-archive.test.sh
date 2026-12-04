#!/usr/bin/env bash
# The agent-facing files stay out of the source archives that a release publishes, and the plugin runtime and its help
# stay in them. The case archives a throwaway repository holding the tracked file names of this checkout and its
# .gitattributes; the checkout under test is never written.
set -euo pipefail

while IFS= read -r name; do
  unset "$name"
done < <(git rev-parse --local-env-vars)

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
scratch="$(mktemp -d "${TMPDIR:-/var/tmp}/release-archive.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
git -C "$repo" ls-files > "$scratch/tracked"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1

failures=0
fail() {
  echo "FAIL $1"
  failures=$((failures + 1))
}

fixture="$scratch/repo"
git init -q "$fixture"
[[ ! -f $repo/.gitattributes ]] || cp "$repo/.gitattributes" "$fixture/"
# One synthetic file per tracked path, and one per agent-facing path that a later change might add.
{
  cat "$scratch/tracked"
  printf '%s\n' AGENTS.md CLAUDE.md repo-config.local.example.yml agent-context.local.example.yml agents/new.md \
    .agents/skills/new/SKILL.md .claude/skills/new/SKILL.md .codex/hooks.json .commandcode/settings.json \
    .muse/hooks.json .opencode/plugins/new.ts .pi/extensions/new.js repo-governance/new/deep/rule.md
} | while IFS= read -r path; do
  [[ $path != .gitattributes ]] || continue
  # A submodule entry is a directory here and carries no file.
  [[ ! -d $repo/$path ]] || continue
  mkdir -p "$fixture/$(dirname "$path")"
  : > "$fixture/$path"
done
git -C "$fixture" add -A -f
git -C "$fixture" -c user.name=test -c user.email=test@example.invalid commit -q -m fixture
git -C "$fixture" archive HEAD | tar -t > "$scratch/archived"

agent_paths='^(AGENTS\.md|CLAUDE\.md|repo-config\.local\.example\.yml|agent-context\.local\.example\.yml)$'
agent_dirs='^(agents|repo-governance|\.agents|\.claude|\.codex|\.commandcode|\.muse|\.opencode|\.pi)/'
leaked="$(grep -E "$agent_paths|$agent_dirs" "$scratch/archived" || true)"
[[ -z $leaked ]] || fail "the archive holds agent-facing files: $(head -n 5 <<< "$leaked" | tr '\n' ' ')"

for path in README.md NEWS.md LICENSE lazy.lua lua/kulala/init.lua doc/kulala.README.txt syntax/http.vim \
  docs/docs/index.md scripts/release.sh; do
  grep -qx "$path" "$scratch/tracked" || continue
  grep -qx "$path" "$scratch/archived" || fail "the archive lost $path"
done
for dir in lua doc syntax docs; do
  grep -q "^$dir/." "$scratch/archived" || fail "the archive holds nothing under $dir/"
done

if ((failures > 0)); then
  echo "release-archive: $failures failure(s)"
  exit 1
fi
echo "release-archive: agent files are left out and the plugin files are kept"
