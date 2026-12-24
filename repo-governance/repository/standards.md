---
description: >-
  Records which ose-rules artifacts this repository adopted and at which commit, what they authorize here, which stacks
  it authors, and which of this repository's rules override them.
when_to_use: >-
  Use before following an adopted document, when adopting from the catalog, or when asking where an agent, skill, or
  rule came from.
---

# Standards and Precedence

## What Was Adopted

The agents in [agents/](../../agents/README.md), the skills in [.agents/skills/](../../.agents/skills/README.md), the
rules they cite, the Lua and shell standards, and the machine-local customization rules were adopted by explicit copy
from ose-rules at commit `3fc68b4`. A copied rule links to the catalog at that commit for a document this repository did
not adopt. No plan system was adopted.

Three sections of the adopted TypeScript standard were refreshed by explicit edit: its Gates section, whose type check
bullet names the `typecheck` gate here; its Illustrative Example, which now names oxlint and oxfmt as the wording of
ose-rules commit eda892551f44e4a07ef7b661b52dc571e11862bd carries; and its Hermetic Unit Tests section, which names
oxlint's rules where the standard named Biome's. The rest of that document still matches the adoption commit.

## Authorization

No adopted document grants a standing permission. Each of these needs the owner's authorization for that one operation:
skipping a hook or gate; a force or history-rewriting Git operation; deleting anything the task did not create; a push,
merge, release, tag, or deploy; and writing in another repository. Production data stores stay closed to agents, and
nothing is ever sent to the upstream project, as [AGENTS.md](../../AGENTS.md) states.

## Delivery and Release

A change reaches `main` through a pull request that passes `quality-gate`, as
[CONTRIBUTING.md](../../CONTRIBUTING.md#delivery) states. Pushing a `v*` version tag, which `make release` and
`make tag` do, creates a GitHub release and deploys the documentation site, so it is releasing and deploying. No agent
has a deploy target here: the releaser agent's Deploy mode refuses, and its other modes still need the owner's request.

## Stacks

The stacks this repository authors are Lua and Bash. The documentation site under `docs/` also holds TypeScript and
React.

- Lua is the plugin runtime inside Neovim, on LuaJIT, with the `vim` host API. The linter is luacheck
  (`.luacheckrc`) and the formatter is StyLua (`stylua.toml`). Tests use busted, at the levels and with the coverage
  floor that [CONTRIBUTING.md](../../CONTRIBUTING.md#test-levels) states.
- Bash runs the gates under `scripts/`. Each script's behaviour test is its `scripts/*.test.sh`, run by the
  `script-tests` gate.

## Precedence

Where an adopted document disagrees with [AGENTS.md](../../AGENTS.md), [CONTRIBUTING.md](../../CONTRIBUTING.md), a
tracked configuration, the gate registry `scripts/gates.tsv`, or a document in this directory, this repository wins. In
particular:

- The gates are the registry's. A gate that an adopted standard names and the registry lacks, such as a language server
  or a shell analyser, is not run here; adding one is the owner's decision. The TypeScript type check is adopted: the
  `typecheck` gate runs `tsc` over the root and docs projects with the pinned TypeScript.
- A new clone is set up with `bash scripts/bootstrap.sh`, which supports x86_64 Linux only. Setup restores repository
  state only; a missing machine tool is reported, not installed.
- Nothing agent-facing goes under `docs/` or into `README.md` or `NEWS.md`: they build the Vimdoc help and the
  documentation site. No decision record is kept under `docs/`.
- Scratch files belong in the ignored `local-tmp/`.
- This repository tracks no environment template and pins no compute guard.
- A procedure that needs a plan, an agent, or a tool this repository did not adopt is not available here; say so instead
  of improvising it.
