#!/usr/bin/env bash
# Regression test for lua/kulala/browser/browser.js (contract C6, C8): a sign-in whose page redirects at once must not exit
# 1. The redirect supersedes the authorize load, and Electron rejects the superseded load as aborted, which is not a
# failure; the base revision exited 0. The test stubs the electron module under node, so no Electron install is needed.
# BROWSER_SCRIPT, when set, is the script under test.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/.." && pwd)"
browser="${BROWSER_SCRIPT:-$repo/lua/kulala/browser/browser.js}"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/browser-redirect-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0

app="$work/app"
mkdir -p "$app/node_modules/electron"
cp "$browser" "$app/browser.js"
printf '{"type":"module"}\n' > "$app/package.json"
printf '{"name":"electron","type":"module","main":"index.js"}\n' > "$app/node_modules/electron/package.json"
cat > "$app/node_modules/electron/index.js" << 'STUB'
// A stand-in for the Electron main-process API that records its calls on STUB_LOG. A load of the authorize page either
// redirects at once (STUB_MODE=redirect) or fails to connect (STUB_MODE=fail). A new load supersedes a pending one, and
// the superseded load rejects as aborted, as Electron does.
import { appendFileSync } from 'node:fs';

const log = (line) => appendFileSync(process.env.STUB_LOG, `${line}\n`);
const handlers = {};
const CALLBACK_PREFIX = 'http://localhost:8080/cb';
let pending = null;

class WebContents {
  session = { clearStorageData: async () => {} };
  on(name, handler) {
    handlers[name] = handler;
  }
  async executeJavaScript() {
    return '';
  }
}

export class BrowserWindow {
  static getAllWindows() {
    return [];
  }
  webContents = new WebContents();
  constructor(options) {
    log(`window ${options.width}x${options.height}`);
  }
  close() {
    log('close');
  }
  loadURL(url) {
    log(`load ${url}`);
    if (pending) {
      pending.reject(new Error(`ERR_ABORTED (-3) loading '${pending.url}'`));
    }
    return new Promise((resolve, reject) => {
      const load = { url, reject };
      pending = load;
      if (!url.startsWith('https://auth.example/')) {
        setTimeout(() => {
          if (pending === load) {
            pending = null;
            resolve();
          }
        }, 5);
        return;
      }
      if (process.env.STUB_MODE === 'fail') {
        setTimeout(() => {
          pending = null;
          reject(new Error("net::ERR_CONNECTION_REFUSED (-102) loading 'https://auth.example/'"));
        }, 0);
        return;
      }
      setTimeout(() => {
        if (pending === load) {
          handlers['will-redirect']?.({ preventDefault: () => log('prevent') }, `${CALLBACK_PREFIX}?code=abc`);
        }
      }, 0);
    });
  }
}

const appHandlers = {};
export const app = {
  whenReady: () => Promise.resolve(),
  on: (name, handler) => {
    appHandlers[name] = handler;
  },
  quit: () => log('quit'),
  exit: (code) => {
    log(`exit ${code}`);
    process.exit(code);
  },
};
STUB

# run_case LABEL MODE: runs the script with the stub, and leaves the stub log and the output in the work directory.
run_case() {
  local mode=$1
  : > "$work/$mode.log"
  out="$(cd "$app" && STUB_MODE=$mode STUB_LOG="$work/$mode.log" timeout 20 node browser.js "https://auth.example/authorize?redirect_uri=$CALLBACK_PREFIX" 2>&1)"
  got=$?
}

# check LABEL COMMAND...: the command must succeed.
check() {
  local label=$1
  shift
  cases=$((cases + 1))
  if "$@"; then
    printf 'ok %s\n' "$label"
  else
    failures=$((failures + 1))
    printf 'FAIL %s (exit %d, output: %s, log: %s)\n' "$label" "$got" "$out" "$(tr '\n' ' ' < "$work/$mode.log")"
  fi
}

CALLBACK_PREFIX='http://localhost:8080/cb'
run_case redirect
redirect_exit=$got
redirect_out=$out
mode=redirect
check "a redirect that supersedes the authorize load exits 0" bash -c "[[ $redirect_exit -eq 0 ]] && ! grep -q '^exit 1' '$work/redirect.log'"
check "the callback load is started with the redirected code" grep -q 'code=abc' "$work/redirect.log"
check "a superseded load is not reported as a failure" bash -c "! grep -q ERR_ABORTED <<< '$redirect_out'"

run_case fail
mode=fail
check "a failed page load is reported on stderr" bash -c "grep -q ERR_CONNECTION_REFUSED <<< '$out'"

if ((failures > 0)); then
  printf 'browser-redirect.test: %d of %d case(s) failed\n' "$failures" "$cases"
  exit 1
fi
printf 'browser-redirect.test: %d case(s) passed\n' "$cases"
