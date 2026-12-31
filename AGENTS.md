# kulala.nvim: agent instructions

kulala.nvim is a Neovim plugin that sends HTTP requests from `*.http` files. It is a fork of Kulala.

## Fork policy

This fork does not track upstream compatibility, since upstream moved to a closed-source backend. Changes never ease
an upstream merge, and no pull request goes upstream.

## Bootstrap

- Install the pinned Node and pnpm first with `mise install`.
- `bash scripts/bootstrap.sh` fills `.tests/` with the pinned tools, including ripgrep (`rg`), runs the frozen
  installs, and sets `core.hooksPath` to `.githooks`. Linux x86_64 only.
- `bash scripts/run.sh health` checks the hooks path, hook files, and pinned tools.

## Runner, gates, and tests

- `scripts/run.sh` is the one entry point for gates and test targets. `scripts/gates.tsv` is the single gate registry;
  `bash scripts/run.sh list` prints it. Hooks and the workflow call the runner; never copy a command list into either.
- Each pull-request entry is one job in `.github/workflows/pr-quality-gate.yml`; the `quality-gate` job is the
  required check.
- Unit tests in `tests/unit` are hermetic; `bash scripts/unit.sh [path ...]` runs them with LuaCov, and
  `scripts/coverage.conf` sets the 99 percent floor. Integration tests are in `tests/functional` and
  `tests/integration`. End-to-end tests in `tests/e2e` run in a real Neovim.
- Targets: `bash scripts/run.sh test:quick` runs the fast checks and unit tests with the coverage floor.
  `test:integration` runs the integration suites. `test:e2e` runs the end-to-end suite, never on a pull request.
  `test:behaviour:coverage` checks the corpus statically.
- `bash scripts/tests.sh paths <path>` runs one spec file or directory. `KULALA_TEST_TIMEOUT` sets the per-process
  limit in seconds (default 1200); a run reaching it exits 124.

## Hooks

- `pre-commit` formats staged Lua files with stylua, then refuses a forbidden path in the Git index, such as a secret
  or machine-local file.
- `commit-msg` checks the Conventional Commits header and line lengths. `pre-push` runs the leak scan over the pushed
  commits.

Do not skip a hook with `--no-verify`.

## Behaviour corpus

- `specs/behaviours/*.feature` holds the Gherkin behaviour specs. `repo-config.yml` under `policies.behaviour` sets
  the corpus and the test levels.
- Each scenario needs a unit test binding: a comment `-- @scenario specs/behaviours/<file>.feature: <name>` directly
  above the test. Integration and end-to-end levels need a binding or an exemption; see [Behaviour
  specs](CONTRIBUTING.md#behaviour-specs).

## Stacks

- Lua: LuaJIT inside Neovim. Checks use `.luacheckrc` (luacheck), `stylua.toml` (StyLua), and busted for the tests.
- Bash: `scripts/` holds the gate scripts. Their `*.test.sh` files run in the `script-tests` gate.
- React appears only under `docs/`. TypeScript also appears under `lua/kulala/`.

## Safety

- Secrets are never committed. Never open an environment file, a `secrets/` or `credentials/` folder, or a
  `*.local.yml` file, and never print environment variables.
- Each of these needs the owner's authorization for one operation: skipping a hook or gate; a force or
  history-rewriting Git operation; deleting anything the task did not create; a push, merge, release, tag, or deploy;
  and writing in another repository.
- `make release` and `make tag` push a `v*` tag, which creates a GitHub release and deploys the documentation
  site. Nothing is sent to upstream.

### Production Data

An agent never connects to, queries, inspects, or changes a production database or other production data store directly.
This covers a direct connection, a client CLI, an ORM, a script, and an MCP or database tool. It holds for read-only
queries too. For production, give only the query or command text, one line on what it does, and what result to paste
back. A human reviews and runs it by hand.

It covers only direct access, not authorized release or deploy tooling, health probes, or local, test, or
agent-created ephemeral data.

## Documentation

- Edit the Markdown sources. `scripts/vimdocs.sh` generates the `doc/*.txt` help files from them. A Markdown change
  includes the regenerated `doc/*.txt` in the same pull request. The `docs-generated` gate fails on any difference.
- Nothing agent-facing goes under `lua/`, `doc/`, `docs/`, `README.md`, or `NEWS.md`. Keep no decision records under
  `docs/`; the command-center repository records boundary decisions.
  Put scratch files in `local-tmp/`.

## Local context

For a project, notes folder, or machine outside this checkout, run `./rhino context list` first. Never commit
`agent-context.local.yml` or copy a listed value into published text. A linked worktree reads the primary checkout's
local files.

## Delivery

- Nobody pushes to `main`. Work on a task branch in a worktree at `worktrees/<task>` (never a sibling), and open a
  pull request against `main`. Whoever merges removes what that delivery created (worktree, branch, build output and
  cache, and `local-tmp/` scratch) in the same session, then proves they are gone. Waiting violates this. No check
  gates it, because only the delivering actor can prove authorship.
- When the owner says propagate, propagasi, adopt, or adopsi to a named project, land it on `origin/main` where one
  exists, else local `main` (uncommitted is fine), and clean up the delivery's artifacts, build cache, and worktrees.
- The `quality-gate` check must pass before a change merges. Commit messages follow
  [CONTRIBUTING.md](CONTRIBUTING.md#commit-messages).
- Never commit credentials, private keys, or tokens. Workflow actions are pinned by full commit SHA.
- Before every push and merge, a leak review of the head, run from the maintainer's command-center repository, must
  pass.
- Agent definitions, skills, rules, and remote-dispatch rules live in the maintainer's command-center repository, and
  this repository keeps none. Never dispatch its work to another machine from here.

### Merge

- Every merge needs the `quality-gate` check green on the current head, the branch up to date with `main` with every
  review conversation resolved, and the leak review of that head passed.
- An agent merges only a pull request that has been ready for review for at least 30 minutes. Only the owner waives
  this, for one named pull request.
- **Pipeline outage:** a run that is missing, cancelled, or failing because the CI service itself is down is not a
  pass. Check the service status, record what you saw, wait, and rerun. Never bypass the required check. A failure
  that persists across unrelated changes is a defect to fix, not an outage.
- Squash with `--match-head-commit`, then remove the worktree and branch.
