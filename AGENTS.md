# AGENTS.md

## What This Repository Is

kulala.nvim is a Neovim plugin that sends HTTP requests from `*.http` files.
It is a fork of Kulala. See [Fork Policy](#fork-policy).

## Bootstrap

- Install the pinned Node and pnpm first with `mise install`.
- `bash scripts/bootstrap.sh` fills `.tests/` with the pinned tools, runs the frozen installs, and sets `core.hooksPath` to
  `.githooks`. Its network use is the installs and the pinned `./rhino`, which downloads itself on first use.
- `bash scripts/run.sh health` checks the hooks path, the hook files, and the pinned tools.
- Pins: `mise.toml` (Node, pnpm), `scripts/tool-pins.conf` (fetched tools), each `package.json`'s lockfile, and the
  converter overlay manifest `lua/kulala/formatter/fmt-overlay/manifest.json`, which moves with `KULALA_FMT_COMMIT`.
  Linux x86_64 only.

## Runner and Registry

- `scripts/run.sh` is the one entry point for gates and test targets.
- `scripts/gates.tsv` is the single gate registry: surface, entry id, type, and command.
  `bash scripts/run.sh list` prints it.
- Hooks and the pull-request workflow call the runner; never copy a command list into either.
- Each pull-request entry is one job in `.github/workflows/pr-quality-gate.yml`, whose step runs
  `run.sh gate pull-request --entry <id>`. The `quality-gate` job is the required aggregate check.
- `bash scripts/check-wiring.sh` proves that every pull-request entry is called exactly once.

## Test Levels

- Unit: `tests/unit`. Each test is hermetic. `bash scripts/unit.sh [path ...]` runs them with LuaCov line
  coverage, and `scripts/coverage.conf` sets the 99 percent floor.
- Integration: `tests/functional` and `tests/integration`, whichever exist.
- End-to-end: `tests/e2e`. Each test runs the plugin in a real Neovim, with the real `curl` and a loopback server.

## Targets

- `bash scripts/run.sh test:quick` runs luacheck, yamllint, the unit tests with the coverage floor, the script
  engine parity test, the converter overlay check, the case-name check, and the behaviour coverage check.
- `bash scripts/run.sh test:integration` runs the functional and integration suites.
- `bash scripts/run.sh test:e2e` runs the end-to-end suite. Only the weekly schedule, pushes to `main`, and manual
  `.github/workflows/e2e.yml` runs do; never a pull request.
- `bash scripts/run.sh test:behaviour:coverage` checks the corpus statically; it runs no test.
- `bash scripts/tests.sh paths <path>` runs one spec file or directory.
- `KULALA_TEST_TIMEOUT` sets the limit, in seconds, of one test process (default 1200). A run that reaches it exits 124.

## Hooks

- `pre-commit` formats staged Lua files with stylua and restages them, then refuses a forbidden path in the Git
  index, such as a secret, environment, or machine-local file.
- `commit-msg` checks the Conventional Commits header and line lengths.
- `pre-push` runs the leak scan over the pushed commits.
- `post-merge` and `post-checkout` run no gate; they regenerate adapters and never fail the operation.

Do not skip a hook with `--no-verify`.

## Behaviour Corpus

- `specs/behaviours/*.feature` holds the Gherkin behaviour specs.
- `repo-config.yml` under `policies.behaviour` sets the corpus and the test levels.
- Each scenario needs a unit test binding: a comment `-- @scenario specs/behaviours/<file>.feature: <name>` directly
  above the test. At the integration and e2e levels it needs a binding or an exemption; see
  [Behaviour specs](CONTRIBUTING.md#behaviour-specs).

## Delivery

- - Nobody pushes to `main`. Work on a task branch in a worktree at `worktrees/<task>`, (never a sibling);
  open a pull request against `main`. Whoever merges immediately removes what that delivery created —
  worktree, branch, build output and cache, and `local-tmp/` scratch — in the same session, then proves they
  are gone. Waiting violates this; no check gates it, because only the delivering actor can prove authorship.
  When the owner says propagate, propagasi, adopt, or adopsi to {{some projects}}, land it on `origin/main`
  where one exists, else local `main` (uncommitted is fine), and clean up the delivery's artifacts, build
  cache, and worktrees.
- The `quality-gate` check must pass before a change merges.
- Commit messages follow the rule in [CONTRIBUTING.md](CONTRIBUTING.md#commit-messages).
- Never commit credentials, private keys, or tokens; the leak scan checks each push and pull request.
- Edit the Markdown sources. `scripts/vimdocs.sh` generates the `doc/*.txt` help files from them.
  A change to the Markdown includes the regenerated `doc/*.txt` in the same pull request.
  The `docs-generated` gate regenerates the help and fails on any difference.
  No workflow pushes branches or opens pull requests.
- Workflow actions are pinned by full commit SHA.

## Production Data

An agent never connects to, queries, inspects, or changes a production database or other production data store
directly. This covers a direct connection, a client CLI, an ORM, a script, and an MCP or database tool. It holds for
a read-only query too. For production, give only the query or command text, one line on what it does, and what
result to paste back. A human reviews and runs it by hand.

It covers only direct access, not authorized release or deploy tooling, health probes, or local, test, or
agent-created ephemeral data.

## Fork Policy

This fork does not track upstream compatibility, because upstream moved to a closed-source backend; changes are
never shaped to ease an upstream merge, and no pull request goes to upstream.

## Coding Agents

- Canonical agents live in [agents/](agents/README.md), skills in [.agents/skills/](.agents/skills/README.md), and the
  rules they cite under [repo-governance/](repo-governance/README.md). Edit those sources, then run
  `./rhino harness adapters generate`. Never edit a generated route.
- Read [Standards and Precedence](repo-governance/repository/standards.md) before following an adopted document: where
  it disagrees with this file or tracked configuration, this repository wins.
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
  release archives.

## Local Context

For tasks needing a project, notes folder, or machine outside this checkout, run `./rhino context list` first and
follow [Local Agent Context](repo-governance/conventions/structure/local-agent-context.md). Never commit
`agent-context.local.yml` or copy a listed value into published text.

## Remote Dispatch

Send compute to another machine only as [Remote Dispatch](repo-governance/development/workflow/remote-dispatch.md)
allows: only to a machine that the context listing names, under every one of its conditions.
