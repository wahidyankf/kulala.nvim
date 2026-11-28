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
The `doc/*.txt` help files are generated from that Markdown, so do not edit them.
Prose must match the [Vale](https://vale.sh) style in `docs/.vale/styles`; the `docs-vale` gate checks it.

Mermaid diagrams are validated with `./rhino md mermaid validate`.
The palette and label limits are in `policies.markdown.mermaid` of `repo-config.yml`.

### Code

When writing code, please follow these configurations:

- [stylua](./stylua.toml): `format-verify` checks every tracked Lua file with `stylua --check`.
- [luacheck](./.luacheckrc): the `lint-luacheck` gate.
- [EditorConfig](./.editorconfig)
- [yamllint](./.yamllint.yaml): the `lint-yamllint` gate.

The pull-request gate runs these checks, so you do not need to run them by hand, though `test:quick` runs two of them.

## Setting up your environment

You need Linux on x86_64, `git`, `curl`, `gcc`, `python3`, `node`, `npm`, `tar`, and `sha256sum`.
Windows is not a test platform: the runner is bash-only, and the pinned tools are for x86_64 Linux.

1. Run `bash scripts/bootstrap.sh`. It fills `.tests/` with the pinned tools and sets `core.hooksPath` to `.githooks`.
   This is the only step that uses the network. Running it again changes nothing once the tools are present.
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

### Gate inventory

The registry is `scripts/gates.tsv`. Hooks and the workflow both call `scripts/run.sh`, so the list lives only there.
Run `bash scripts/run.sh list` to print it.

| Surface | Entry id | Type | Command | Workflow job |
| --- | --- | --- | --- | --- |
| `pre-commit` | `format-staged` | format | `bash scripts/format-staged.sh` | local hook `.githooks/pre-commit` |
| `commit-msg` | `commit-message` | message-lint | `bash scripts/check-commit-message.sh "$@"` | local hook `.githooks/commit-msg` |
| `pre-push` | `leak-scan-range` | leak-scan | `bash scripts/leak-scan.sh pre-push` | local hook `.githooks/pre-push` |
| `pull-request` | `format-verify` | check | `bash scripts/format-verify.sh` | `format-verify` |
| `pull-request` | `lint-luacheck` | check | `luacheck lua tests` | `lint-luacheck` |
| `pull-request` | `lint-yamllint` | check | `bash scripts/lint-yaml.sh` | `lint-yamllint` |
| `pull-request` | `docs-vale` | check | `bash scripts/lint.sh check-docs` | `docs-vale` |
| `pull-request` | `commit-messages` | check | `bash scripts/check-commit-range.sh` | `commit-messages` |
| `pull-request` | `leak-scan` | leak-scan | `bash scripts/leak-scan.sh pull-request` | `leak-scan` |
| `pull-request` | `wiring` | check | `bash scripts/check-wiring.sh` | `wiring` |
| `pull-request` | `test-quick` | test | `bash scripts/run.sh test:quick` | `test-quick` |
| `pull-request` | `test-integration` | test | `bash scripts/run.sh test:integration` | `test-integration` |
| `pull-request` | `behaviour-coverage` | check | `bash scripts/run.sh test:behaviour:coverage` | `behaviour-coverage` |
| `pull-request` | `mermaid` | check | `./rhino md mermaid validate` | `mermaid` |

The local hooks run the entries of their own surface only:
`pre-commit` formats staged Lua files and restages them, `commit-msg` checks the message,
and `pre-push` scans the pushed commits for leaks.

### Test targets

Run the targets with `bash scripts/run.sh <target>`. The old `make test` target is gone.

- `test:quick` runs the luacheck and yamllint entries, the unit tests in `tests/unit` when that directory exists,
  and the behaviour coverage check.
- `test:integration` runs the busted suites in `tests/functional` and `tests/integration`, whichever exist.
- `test:behaviour:coverage` checks the behaviour corpus statically. It runs no test.
- `test:e2e` is not present. This repository has no end-to-end tests, so it has no target and no workflow for one.

### Behaviour specs

Behaviour specs are Gherkin files in `specs/behaviours`. The corpus and its test levels are set in
`policies.behaviour` of `repo-config.yml`. A test file binds a scenario with a `@scenario` reference
at the level the policy names. The bindings are being added with the test files. Until every scenario is bound,
`test:behaviour:coverage` fails and reports each unbound scenario.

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

### Docker images are gone

The Docker test runner, its Dockerfiles, and the `docker-build`, `docker-push`, and `test_ci` targets are removed.
CI runs on GitHub-hosted Ubuntu runners with no container. Nothing in this repository builds or pulls an image.

## Fork Policy

This fork does not track upstream compatibility, because the upstream moved to a closed-source backend. So changes are
never shaped to ease an upstream merge, and no pull request goes to upstream.

## Community

Discussions about this fork take place in its issues and pull requests in this repository.
Keep them public, and do not move them to private channels.
