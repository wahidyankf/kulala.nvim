#!/usr/bin/env bash
# Regression test for .opencode/plugins/generate-adapters.ts (contract C6, C8). The first generation must start without
# being awaited, so setup returns at once and the session.created subscription is live while that first run is still
# active, and an event emitted then is observed. The plugin runs in a fixture tree with a slow stand-in for
# scripts/generate-local-adapters.sh, so the test measures timing, not the real adapters. OPENCODE_PLUGIN_SOURCE, when
# set, is the plugin under test; an earlier revision that awaits the first run must fail this test.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/.." && pwd)"
source_plugin="${OPENCODE_PLUGIN_SOURCE:-$repo/.opencode/plugins/generate-adapters.ts}"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/opencode-generate-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0

fixture="$work/tree"
mkdir -p "$fixture/.opencode/plugins" "$fixture/scripts"
cp "$source_plugin" "$fixture/.opencode/plugins/generate-adapters.ts"
printf '{"type":"module"}\n' > "$fixture/package.json"
cat > "$fixture/scripts/generate-local-adapters.sh" << 'STUB'
#!/usr/bin/env bash
# A slow stand-in: it records when a run starts and when it ends.
printf 'start\n' >> "$RUN_LOG"
sleep 2
printf 'end\n' >> "$RUN_LOG"
STUB

cat > "$work/driver.mjs" << 'DRIVER'
import { readFileSync } from 'node:fs';

const [pluginPath, runLog] = process.argv.slice(2);
// True once the first stand-in run has written its end line.
const firstRunEnded = () => {
  try {
    return readFileSync(runLog, 'utf8').includes('end');
  } catch {
    return false;
  }
};
const observed = { subscribedWhileRunActive: false, observedWhileRunActive: false, setupMs: -1 };
const event = {
  subscribe() {
    observed.subscribedWhileRunActive = !firstRunEnded();
    return (async function* () {
      yield { type: 'session.created' };
      // The consumer asks for the next event only after handling this one, so this runs when the handler has returned.
      observed.observedWhileRunActive = !firstRunEnded();
    })();
  },
};
const plugin = (await import(pluginPath)).default;
const started = Date.now();
await plugin.setup({ event });
observed.setupMs = Date.now() - started;
// Give the stand-in run time to finish before reporting.
await new Promise((resolve) => setTimeout(resolve, 2500));
console.log(JSON.stringify(observed));
DRIVER

export RUN_LOG="$work/runs.log"
: > "$RUN_LOG"
result="$(cd "$fixture" && timeout 30 node "$work/driver.mjs" "$fixture/.opencode/plugins/generate-adapters.ts" "$RUN_LOG" 2>&1)"
echo "$result" | tail -3

# check LABEL COMMAND...: the command must succeed on the driver's JSON output.
check() {
  local label=$1
  shift
  cases=$((cases + 1))
  if "$@"; then
    printf 'ok %s\n' "$label"
  else
    failures=$((failures + 1))
    printf 'FAIL %s (%s)\n' "$label" "$result"
  fi
}

check "the subscription is live while the first run is active" bash -c 'grep -q "\"subscribedWhileRunActive\":true" <<< "$0"' "$result"
check "a session.created emitted during the first run is observed" bash -c 'grep -q "\"observedWhileRunActive\":true" <<< "$0"' "$result"
check "setup returns before the first run ends" bash -c '
  ms="$(sed -n "s/.*\"setupMs\":\\([0-9-]*\\).*/\\1/p" <<< "$0")"
  [[ -n $ms ]] && ((ms < 1000))' "$result"

if ((failures > 0)); then
  printf 'opencode-generate-adapters.test: %d of %d case(s) failed\n' "$failures" "$cases"
  exit 1
fi
printf 'opencode-generate-adapters.test: %d case(s) passed\n' "$cases"
