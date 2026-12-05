# AGENTS.md

## What This Repository Is

kulala.nvim is a Neovim plugin that sends HTTP requests from `*.http` files.
It is a fork of Kulala. See [Fork Policy](#fork-policy).

## Bootstrap

- `bash scripts/bootstrap.sh` fills `.tests/` with the pinned tools and sets `core.hooksPath` to `.githooks`.
  It is the only step that uses the network, apart from the pinned `./rhino`, which downloads itself on first use.
  Running it again changes nothing once the tools are present. Its last step generates this machine's agent adapters.
- `bash scripts/run.sh health` checks the hooks path, the hook files, and the pinned tools.
- Pinned versions live in `scripts/tool-pins.conf`. Linux x86_64 only.

## Runner and Registry

- `scripts/run.sh` is the one entry point for gates and test targets.
- `scripts/gates.tsv` is the single gate registry: surface, entry id, type, and command.
  `bash scripts/run.sh list` prints it.
- Hooks and the pull-request workflow call the runner. Never copy a command list into a hook or a workflow.
- Each pull-request entry is one job in `.github/workflows/pr-quality-gate.yml`. Its one step runs
  `run.sh gate pull-request --entry <id>`. The `quality-gate` job is the required aggregate check.
- `bash scripts/check-wiring.sh` proves that every pull-request entry is called exactly once.

## Test Levels

- Unit: `tests/unit`. Each test is hermetic. `bash scripts/unit.sh [path ...]` runs them with LuaCov line
  coverage, and `scripts/coverage.conf` sets the 99 percent floor.
- Integration: `tests/functional` and `tests/integration`, whichever exist.
- End-to-end: `tests/e2e`. Each test runs the plugin in a real Neovim, with the real `curl` and a loopback server.

## Targets

- `bash scripts/run.sh test:quick` runs luacheck, yamllint, the unit tests with the coverage floor, and the
  behaviour coverage check.
- `bash scripts/run.sh test:integration` runs the functional and integration suites.
- `bash scripts/run.sh test:e2e` runs the end-to-end suite. Only the weekly schedule, pushes to `main` and manual
  runs of `.github/workflows/e2e.yml` run it, never a pull request.
- `bash scripts/run.sh test:behaviour:coverage` checks the behaviour corpus statically. It runs no test.
- `bash scripts/tests.sh paths <path>` runs one spec file or directory.
- `KULALA_TEST_TIMEOUT` sets the limit, in seconds, of one test process (default 1200). A run that reaches it exits 124.

## Hooks

- `pre-commit` formats staged Lua files with stylua and restages them, then refuses a forbidden path in the Git
  index, such as a secret, environment, or machine-local file.
- `commit-msg` checks the Conventional Commits header and line lengths.
- `pre-push` runs the leak scan over the pushed commits.
- `post-merge` and `post-checkout` run no gate. They regenerate agent adapters and never fail the Git operation.

Do not skip a hook with `--no-verify`.

## Behaviour Corpus

- `specs/behaviours/*.feature` holds the Gherkin behaviour specs.
- `repo-config.yml` under `policies.behaviour` sets the corpus and the test levels.
- Each scenario needs a unit test binding: a comment `-- @scenario specs/behaviours/<file>.feature: <name>` directly
  above the test. At the integration and e2e levels it needs a binding or an exemption; see
  [Behaviour specs](CONTRIBUTING.md#behaviour-specs).

## Delivery

- Nobody pushes to `main`. Work on a task branch in a worktree at `worktrees/<task>`, never a sibling, and open a pull
  request against `main`. Remove both after the merge.
- The `quality-gate` check must pass before a change merges.
- Commit messages follow the rule in [CONTRIBUTING.md](CONTRIBUTING.md#commit-messages).
- Never commit credentials, private keys, or tokens. The leak scan checks each push and each pull request.
- Edit the Markdown sources. `scripts/vimdocs.sh` generates the `doc/*.txt` help files from them.
  A change to the Markdown includes the regenerated `doc/*.txt` in the same pull request.
  The `docs-generated` gate regenerates the help and fails on any difference.
  No workflow pushes branches or opens pull requests.
- Workflow actions are pinned by full commit SHA.

## Production Data

An agent never connects to, queries, inspects, or changes a production database or other production data store
directly. This covers a direct connection, a client CLI, an ORM, a script, and an MCP or database tool. It holds for
a read-only query too. For production, the agent's only output is the query or command text, with one line saying
what it does and what result to paste back. A human reviews and runs it by hand.

This rule limits only an agent's direct access to a production database or data store. It does not cover release or
deploy tooling the user has authorized (including its migration and convergence steps), health, readiness, and
revision probes, or local data such as a vault, local files, and local, test, and agent-created ephemeral databases.

## Fork Policy

This fork does not track upstream compatibility, because the upstream moved to a closed-source backend. So changes are
never shaped to ease an upstream merge, and no pull request goes to upstream.

## Coding Agents

- Canonical agents live in [agents/](agents/README.md), skills in [.agents/skills/](.agents/skills/README.md), and the
  rules they cite under [repo-governance/](repo-governance/README.md). Edit those sources, then run
  `./rhino harness adapters generate`. Never edit a generated route.
- Read [Standards and Precedence](repo-governance/repository/standards.md) before following an adopted document: where
  one disagrees with this file or with a tracked configuration, this repository wins.
- Skill routes and `CLAUDE.md` are committed. Agent adapters are generated on each machine and ignored: see
  [Harness Adapters](repo-governance/development/agents/harness-adapters.md). Git hooks, the bootstrap, and harness
  session starts regenerate them: see
  [Adapter Generation Hooks](repo-governance/development/agents/harness-adapters/004-adapter-generation-hooks.md).
- One person's models go in the ignored `repo-config.local.yml`, shaped like
  [repo-config.local.example.yml](repo-config.local.example.yml): see
  [Local Configuration](repo-governance/conventions/structure/local-configuration.md).
- Never open a `*.local.yml` file, an environment file, or a `secrets` or `credentials` folder, and never print
  environment variables.
- Keep agent files out of `lua/`, `doc/`, `docs/`, `README.md`, and `NEWS.md`. `.gitattributes` keeps them out of
  the release source archives.

## Local Context

When a task needs a project, notes folder, or machine outside this checkout, run `./rhino context list` first and follow
[Local Agent Context](repo-governance/conventions/structure/local-agent-context.md). Its values come from the ignored
`agent-context.local.yml`, shaped like [agent-context.local.example.yml](agent-context.local.example.yml). Never commit
that file or copy a listed value into published text.

## Remote Dispatch

Send compute to another machine only as [Remote Dispatch](repo-governance/development/workflow/remote-dispatch.md)
allows: only to a machine that the context listing names, under every one of its conditions.
