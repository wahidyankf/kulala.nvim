# End-to-End Tests

The end-to-end level (contract C12) runs the plugin the way a user does: through its public API, in a real Neovim,
with the real `curl` binary. A test may use anything on the machine. Each test that needs a server starts one itself.

## What a test does

- It calls the public run API (`kulala.run`) on a `.http` file that it has written to a scratch folder.
- It runs the request with the real `curl`, against a loopback server that `helper.lua` starts with `vim.uv`.
- The server binds `127.0.0.1` on port 0, so the system picks a free port. The test needs no internet connection.
- It asserts two things: what the plugin shows (the response history and the result buffer), and what the server
  received (method, target, headers and body).

Nothing is mocked. The file system, Neovim and `curl` are the real ones.

## Files

- `helper.lua` starts the server and records each request. It also gives each test a fresh configuration through the
  plugin's own `setup`, a fresh buffer, and waits with a timeout. Its waits fail with the name of what they waited for.
- Each `*_spec.lua` file holds the examples for one group of behaviours. Each example is bound to a scenario in
  `specs/behaviours` by a `@scenario` comment above its test.
- The other `*_helper.lua` and `*_support.lua` files hold the setup that one group of specs shares.

## Running it

Run `bash scripts/run.sh test:e2e`. It runs the specs under this folder with the pinned busted, under the same timeout
as the other test targets. Run `bash scripts/bootstrap.sh` first if the pinned tools are missing.

The level is not a pull-request gate. The workflow `.github/workflows/e2e.yml` runs it on a weekly schedule, on
pushes to `main`, and by hand. The `policies.behaviour.levels.e2e` entry in `repo-config.yml` names the spec
glob for the behaviour coverage check.
