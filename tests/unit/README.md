# Unit Tests

The unit level (contract C12) holds the specs under this directory. A unit test may touch nothing outside the Lua
process: no clock, file system, network, environment, process, or randomness. It uses doubles only. Run the level with
```bash scripts/unit.sh```, which also measures coverage (see [Coverage](#coverage)).

## What a unit test may touch

Two mechanisms keep the level hermetic (Lua stack standard, Hermetic Unit Tests). They are enforced, not reviewed.

- **luacheck** (`.luacheckrc`): io and os are out of scope in every `*_spec.lua` under this directory, so each use is an
  undefined-global finding.
- **Runtime** (`tests/unit/hermetic.lua`): busted loads it for every run. Around each test in a spec file under this
  directory, it replaces the banned calls with stubs. A stub raises an error whose message begins
  `hermetic unit test:` and names the call. Each replaced value is restored after the test, so busted, luassert and
  LuaCov keep the real functions.

The runtime helper covers what luacheck cannot express:

- **Lua stdlib:** `io.open`, `io.popen`, `io.lines`, `io.tmpfile`; `os.execute`,
  `os.getenv`, `os.remove`, `os.rename`, `os.tmpname`; `os.time`, `os.clock`, `os.date`;
  `math.random`, `math.randomseed`.
- **Neovim functions:** `vim.fn` for the system, jobs, files, directories, the environment, executables, paths,
  and the clock (`system`, `jobstart`, `readfile`, `writefile`, `filereadable`, `mkdir`,
  `getenv`, `tempname`, `glob`, `stdpath`, `localtime` and others).
- **Neovim host:** `vim.system`, and `vim.env` for reads and writes.
- **libuv:** `vim.uv` and `vim.loop` (the same table): every `fs_*` call, sockets and pipes, processes,
  the DNS lookups, the environment, the clock (`hrtime`, `gettimeofday`, `clock_gettime`, `now`,
  `sleep`), and the working directory.
- **Modules:** `require` of `socket`, `ssl`, `lfs`, `posix`, `cURL` and `system`, and of their
  submodules.

**Plugin state.** Before each test, `hermetic.lua` puts back the request history in `kulala.db`: `global_data.responses`,
`current_response_pos`, `previous_response_pos` and `replay`. A spec does not reset them itself. A module that no test has
loaded holds no state, so nothing is reset for it.

### The allowed editor loop

These calls stay allowed. They touch the Neovim event loop only, with no external boundary.

- `vim.uv.new_timer`: timers that the plugin schedules. A test may wait on one with `vim.wait`.
- `vim.schedule`, `vim.defer_fn` and `vim.wait`: deferred callbacks and bounded waits on the same loop.
- `unit.waits` (`tests/unit/waits.lua`): `holds`, `until_true` and `drain`. A spec waits with these, on the condition it
  needs, never with a bare delay; the timeout is five seconds and only bounds a failure.
- `vim.api` on buffers, windows and keymaps: in-memory editor state that the test creates and discards.
- `require` of repository modules: Neovim's loader reads the Lua source of the code under test through `vim.uv`. The
  helper lifts its stubs for that one load, so loading a module works. A banned module name is still refused.

Network denial is not feasible on this host: `unshare` is refused. The mechanical ban above still applies.

### Scheduled callbacks

A callback that `vim.schedule` or `vim.defer_fn` queues during a test is recorded. An error it raises fails that test, and the
failure names the error and where the callback was queued. A test that expects work on the event loop waits for it in its
body, while its doubles are installed (`vim.wait` or the spec's own wait helper). The helper waits, up to five seconds,
at the end of the test for any callback still queued, then drops the rest and closes the timers still running, so none
runs later.

## Adding a double

A spec never names a banned call. It doubles the production wrapper around the call, for that test only:

```lua
local Fs = require("kulala.utils.fs")

it("treats an existing file as readable", function()
  stub(Fs, "file_exists", true) -- replaces the wrapper around the file system for this test only
  assert.is_true(Fs.file_exists("request.http"))
end)
```

If a unit test needs a banned call that has no wrapper, the production code needs a seam first. Add the seam in
`lua/` with its own change, or move the test to `tests/functional` with its real subject. Do not loosen the helper.

## Binding comments

A test covers a behaviour scenario with one comment line above it, in the form
`-- @scenario <feature-path>: <scenario name>`. The feature path is repository-relative and ends in `.feature`. The
scenario name is copied verbatim. The level comes from this file's location, never from the line.

```lua
-- @scenario specs/behaviours/http-curl-flags.feature: Additional curl options are added to every request
it("adds the extra options", function()
  -- ...
end)
```

## Running

- `bash scripts/unit.sh`: the unit level with coverage, and the report under `.tests/coverage`.
- `bash scripts/run.sh test:quick`: linters, the unit level, the coverage floor, and the behaviour-corpus check.
- `bash scripts/tests.sh paths tests/unit`: an ad-hoc run without coverage. The hermetic rules still apply.

Set `KULALA_COVERAGE_DIR` to a directory of your own, such as `.tests/coverage-a`, to keep one run's stats and report
apart from the default `.tests/coverage`; runs with different directories can run at the same time. Pass spec paths
relative to the root to run only those, for example `bash scripts/unit.sh tests/unit/behaviours/cli-run_spec.lua`, to
measure one module's specs. The report is still written to that directory, so its `Total` line and per-file lines
show the coverage of the given specs alone.

## Coverage

- The floor is 99 percent line coverage, set as `COVERAGE_FLOOR` in `scripts/coverage.conf` and checked by
  `scripts/coverage-floor.sh` (contract C15).
- The floor reads the unit run alone. Integration and end-to-end coverage are never added to it.
- The instrument is LuaCov, started with `jit.off()` before any plugin code loads. Stats are saved at shutdown only.
  Only hit versus zero is reliable: exact per-line counts can differ between runs.
- Measured code: every file under `lua/` at its absolute path. An untouched file counts as 0 percent.
- Excluded, by named category (see `.luacov`):
  - vendored third-party code: `lua/cli/argparse.lua` (argparse) and `lua/kulala/lib/shlex/` (shlex), third-party
    modules kept in the tree.
