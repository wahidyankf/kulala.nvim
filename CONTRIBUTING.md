# Contributing to kulala.nvim

Thanks for checking out this fork of Kulala!
We are glad to hear from you.

Read the [Fork Policy](#fork-policy) first. This fork does not send pull requests upstream.

## Table of Contents

0. [Types of contributions we're looking for](#types-of-contributions-were-looking-for)
0. [Ground rules & expectations](#ground-rules--expectations)
0. [How to contribute](#how-to-contribute)
0. [Style guide](#style-guide)
0. [Setting up your environment](#setting-up-your-environment)
0. [Development and pull requests](#development-and-pull-requests)
0. [Coding agents](#coding-agents)
0. [Fork Policy](#fork-policy)
0. [Community](#community)

## Types of contributions we're looking for

There are many ways you can directly contribute to this fork:

- Feature requests
- Bug reports
- Code contributions
- Writing or editing documentation

## Ground rules & expectations

Before we get started,
here are a few things we expect from you (and that you should expect from others):

- Be kind and thoughtful in your conversations around this project.
  We all come from different backgrounds and projects,
  which means we likely have different perspectives on "how open source is done."
  Try to listen to others rather than convince them that your way is correct.
- Kulala is released with a [Contributor Code of Conduct](./CODE_OF_CONDUCT.md).
  By participating in this project, you agree to abide by its terms.
- Your change must pass the pull-request quality gate.
  The `quality-gate` check must be green before a change merges.
- When adding content, please consider if it is widely valuable.
  Please don't add references or links to things you or your employer have created,
  as others will do so if they appreciate it.

## How to contribute

Start by searching through this repository's pull requests to
see whether someone else has raised a similar idea or question.

If you don't see your idea listed, and you think it fits into the goals of this project,
create a task branch and open a pull request against `main`.
Never push straight to `main`.

## Style guide

### Documentation

Write documentation in Markdown under `docs/docs`, `NEWS.md`, and `README.md`.
The `doc/*.txt` help files are generated from that Markdown by `scripts/vimdocs.sh`, so do not edit them.
A change to the Markdown must include the regenerated `doc/*.txt` in the same pull request.
The `docs-generated` gate regenerates the help and fails on any difference, and it names each file that differs.
Run `bash scripts/vimdocs.sh` and commit `doc/` to fix it.
Prose must match the [Vale](https://vale.sh) style in `docs/.vale/styles`; the `docs-vale` gate checks it.

Mermaid diagrams are validated with `./rhino md mermaid validate`.
The palette and label limits are in `policies.markdown.mermaid` of `repo-config.yml`.

### Code

When writing code, please follow these configurations:

- [stylua](./stylua.toml): `format-verify` checks every tracked Lua file with `stylua --check`.
- [luacheck](./.luacheckrc): the `lint-luacheck` gate.
- [EditorConfig](./.editorconfig)
- [yamllint](./.yamllint.yaml): the `lint-yamllint` gate.
- [oxlint](./.oxlintrc.json): the `js-lint` gate, the canonical configuration, over every tracked JavaScript and TypeScript file the repository owns.
- [oxfmt](./.oxfmtrc.json): the `js-format` gate, over the JavaScript, TypeScript, and package JSON the repository owns.

The pull-request gate runs these checks, so you do not need to run them by hand, though `test:quick` runs two of them.

## Setting up your environment

You need Linux on x86_64, `git`, `curl`, `gcc`, `python3`, `tar`, `sha256sum`, and [mise](https://mise.jdx.dev).
Run `mise install` in the checkout. `mise.toml` pins Node 24.24.0 and pnpm 12.29.0, and `bootstrap.sh` refuses any other version.
Windows is not a test platform: the runner is bash-only, and the pinned tools are for x86_64 Linux.

1. Run `bash scripts/bootstrap.sh`. It fills `.tests/` with the pinned tools and sets `core.hooksPath` to `.githooks`.
   This is the only step that uses the network, apart from the pinned `./rhino`, which downloads itself on first use.
   Running it again changes nothing once the tools are present.
   Its last step generates the [coding agent](#coding-agents) adapters for this machine.
2. Run `bash scripts/run.sh health`. It checks the hooks path, the hook files, and the pinned tools.
   It exits non-zero and names each finding. Run the bootstrap again to repair them.
3. Optional: run `bash scripts/install-neovim.sh` to install the pinned Neovim 0.11.7 into `.tests/tools`.
   The pull-request workflow uses it. Local developers use their own Neovim, and the runner uses `.tests/tools/bin`
   first when that directory holds one.

## Development and pull requests

### Delivery

Make each change on a task branch and open a pull request against `main`.
The pull-request workflow, `.github/workflows/pr-quality-gate.yml`, runs on every pull request to `main`.
It has one job for each gate entry in the table below, and each job is named by its entry id.
The `quality-gate` job is the one result to require: it fails unless every other job succeeded.

### Releases

Run `make release` from a clean `main`. It runs `scripts/tag.sh`, which reads the version in
`lua/kulala/globals/init.lua`, creates the tag `vX.Y.Z`, and pushes it. The push starts `.github/workflows/release.yml`,
which creates the GitHub release with generated notes. The wiring check fails any workflow file that has no active
trigger (rule W09) or is not exactly one YAML document (rule W10) in `scripts/check-wiring.sh`.

### Gate inventory

The registry is `scripts/gates.tsv`. Hooks and the workflow both call `scripts/run.sh`, so the list lives only there.
Run `bash scripts/run.sh list` to print it.

| Surface | Entry id | Type | Command | Runs as |
| --- | --- | --- | --- | --- |
| `pre-commit` | `format-staged` | format | `bash scripts/format-staged.sh` | local hook |
| `pre-commit` | `staged-environment` | check | `bash scripts/check-tracked-paths.sh` | local hook |
| `commit-msg` | `commit-message` | message-lint | `bash scripts/check-commit-message.sh "$@"` | local hook |
| `pre-push` | `leak-scan-range` | leak-scan | `bash scripts/leak-scan.sh pre-push` | local hook |
| `pull-request` | `format-verify` | check | `bash scripts/format-verify.sh` | `format-verify` |
| `pull-request` | `lint-luacheck` | check | `luacheck lua tests` | `lint-luacheck` |
| `pull-request` | `lint-yamllint` | check | `bash scripts/lint-yaml.sh` | `lint-yamllint` |
| `pull-request` | `js-format` | check | `bash scripts/js-format-verify.sh` | `js-format` |
| `pull-request` | `js-lint` | check | `bash scripts/js-lint.sh` | `js-lint` |
| `pull-request` | `typecheck` | check | `bash scripts/typecheck.sh` | `typecheck` |
| `pull-request` | `docs-vale` | check | `bash scripts/lint.sh check-docs` | `docs-vale` |
| `pull-request` | `docs-generated` | check | `bash scripts/docs-generated.sh` | `docs-generated` |
| `pull-request` | `commit-messages` | check | `bash scripts/check-commit-range.sh` | `commit-messages` |
| `pull-request` | `leak-scan` | leak-scan | `bash scripts/leak-scan.sh pull-request` | `leak-scan` |
| `pull-request` | `wiring` | check | `bash scripts/check-wiring.sh` | `wiring` |
| `pull-request` | `script-tests` | check | `bash scripts/run.sh script-tests` | `script-tests` |
| `pull-request` | `test-quick` | test | `bash scripts/run.sh test:quick` | `test-quick` |
| `pull-request` | `test-integration` | test | `bash scripts/run.sh test:integration` | `test-integration` |
| `pull-request` | `behaviour-coverage` | check | `bash scripts/run.sh test:behaviour:coverage` | `behaviour-coverage` |
| `pull-request` | `mermaid` | check | `./rhino md mermaid validate` | `mermaid` |
| `pull-request` | `tracked-paths` | check | `bash scripts/check-tracked-paths.sh` | `tracked-paths` |
| `pull-request` | `repo-config` | check | `./rhino repo-config validate` | `repo-config` |
| `pull-request` | `harness-adapters` | check | `./rhino harness adapters validate` | `harness-adapters` |
| `pull-request` | `word-budget` | check | `./rhino governance word-budget validate` | `word-budget` |
| `pull-request` | `remote-dispatch-refusal` | check | `bash scripts/check-remote-dispatch-refusal.sh` | `remote-dispatch-refusal` |
| weekly schedule and `main` | none (target `test:e2e`) | test | `bash scripts/run.sh test:e2e` | `test-e2e` (e2e.yml) |

The `test:e2e` row is not a registry entry. Its workflow runs it on a weekly schedule and on pushes to `main`,
never on a pull request.

The `docs-generated` entry runs `scripts/vimdocs.sh` in a scratch copy of the tracked files and compares the result
with the committed `doc/*.txt`. It needs pandoc, which `bash scripts/install-pandoc.sh` installs at the pinned version,
and `lua5.4` from the system packages. A missing tool fails the gate; it never passes it.

The Vimdoc workflow, `.github/workflows/vimdocs.yml`, builds the same help on each push to `main` that changes
Markdown, and it fails when the build changes `doc/`. No workflow pushes a branch or opens a pull request: the generated
help is a checked artifact, and a fix is a commit made by the author.

The local hooks in `.githooks` run the entries of their own surface only:
`pre-commit` formats staged Lua files and restages them, then refuses a forbidden path in the Git index;
`commit-msg` checks the message; and `pre-push` scans the pushed commits for leaks.
The `post-merge` and `post-checkout` hooks run no entry. They regenerate the
[coding agent](#coding-agents) adapters and never fail the Git operation.

`scripts/check-tracked-paths.sh` refuses the paths that `environment.staged` in `repo-config.yml` forbids: secret and
environment files, `*.local.yml` files, generated agent adapters, and machine-local tool files. It judges names only.

### Test levels

The tests run at three levels.

- Unit: `tests/unit`. Each test is hermetic. `bash scripts/unit.sh [path ...]` runs them with LuaCov line coverage,
  and `scripts/coverage-floor.sh` checks the 99 percent floor in `scripts/coverage.conf` against the unit run alone.
- Integration: `tests/functional` and `tests/integration`, whichever exist. They run without coverage.
- End-to-end: `tests/e2e`. Each test runs the plugin in a real Neovim with the real `curl`, against a loopback server
  that it starts. `.github/workflows/e2e.yml` runs it on a weekly schedule, on pushes to `main`, and by hand. It never
  runs on a pull request.

### Test targets

Run the targets with `bash scripts/run.sh <target>`.

- `test:quick` runs luacheck, yamllint, the unit tests with the coverage floor, the script engine parity test,
  the converter overlay check, the case-name check, and the behaviour coverage check.
- `test:integration` runs the busted suites in `tests/functional` and `tests/integration`, whichever exist.
- `test:e2e` runs the end-to-end suite in `tests/e2e`.
- `test:behaviour:coverage` checks the behaviour corpus statically. It runs no test.

Each test process stops after `KULALA_TEST_TIMEOUT` seconds (default 1200). The run then exits 124.
To run one spec, use `bash scripts/tests.sh paths <path>`, for example
`bash scripts/tests.sh paths tests/unit/behaviours/cli-run_spec.lua`. `bash scripts/unit.sh` writes its report to
`.tests/coverage`, or to `KULALA_COVERAGE_DIR` when that is set.

### Behaviour specs

Behaviour specs are Gherkin files in `specs/behaviours`. The corpus and its test levels are set in
`policies.behaviour` of `repo-config.yml`. A test binds a scenario with a comment
`-- @scenario specs/behaviours/<file>.feature: <name>` directly above the test. Each scenario needs a unit binding.
At the integration and e2e levels it needs a binding or an exemption: a comment
`# Exemption(<level>): <reason>; alternative-proof: <path>` directly above the scenario's `@<level>-exempt` tag in
the feature file. `test:behaviour:coverage` fails for any scenario that lacks one of these.

### Hooks and bootstrap

Bootstrap installs the hooks path. If the health check reports a missing hook or tool, run bootstrap again.
Do not skip a hook with `--no-verify`. A failing hook means the change is not ready.

### Commit messages

A commit header reads `<type>(<scope>)!: <subject>`. The scope and the `!` are optional.
The types are `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, and `revert`.
Leave one blank line after the header, and keep every line at 100 characters or fewer.
The `commit-msg` hook checks each message, and the `commit-messages` gate checks every commit in a pull request.

### Leak scan

The `pre-push` hook and the `leak-scan` gate screen commits with the public-safety checks in `scripts/public-safety`.
Never commit credentials, private keys, or tokens.

### Containers

CI runs on GitHub-hosted Ubuntu runners with no container. Nothing in this repository builds or pulls an image.

## Coding agents

Canonical agent definitions are in [agents/](agents/README.md), their skills in
[.agents/skills/](.agents/skills/README.md), and the rules they cite in
[repo-governance/](repo-governance/README.md). [AGENTS.md](AGENTS.md) is the instruction file, and `CLAUDE.md` imports
it. Profiles for Claude Code, Codex, OpenCode, Command Code, Muse, and Pi are in `repo-config.yml`.

Skill routes and `CLAUDE.md` are committed. Agent adapters are generated on each machine and ignored by Git.
The [adapter generation hooks](repo-governance/development/agents/harness-adapters/004-adapter-generation-hooks.md)
do it, or run `./rhino harness adapters generate`. After a change to a canonical agent, skill, or profile, run that
command and commit any changed skill route.

Two optional files customize one machine. Git ignores both, and no tracked file holds their values.

- `repo-config.local.yml` binds other models and efforts. Copy
  [repo-config.local.example.yml](repo-config.local.example.yml).
- `agent-context.local.yml` names places and machines an agent may use, read with `./rhino context list`. Copy
  [agent-context.local.example.yml](agent-context.local.example.yml).

A linked worktree reads the primary checkout's local files.

Agent files stay out of the plugin runtime, the Vimdoc help, the documentation site, and the release source archives
(`.gitattributes`).

## Fork Policy

This fork does not track upstream compatibility, because the upstream moved to a closed-source backend. So changes are
never shaped to ease an upstream merge, and no pull request goes to upstream.

## Community

Discussions about this fork take place in its issues and pull requests in this repository.
Keep them public, and do not move them to private channels.
