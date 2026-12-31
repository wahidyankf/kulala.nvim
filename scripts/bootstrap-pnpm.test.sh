#!/usr/bin/env bash
# Hermetic self-test for the pnpm link of scripts/bootstrap.sh, which is ensure_pnpm_link in scripts/bootstrap-pnpm.sh.
# The test sources that file and runs the function alone. Every path lies under a scratch directory under TMPDIR
# (default /var/tmp). The bin directory is reached through a symlinked alias, and PATH holds its canonical spelling,
# as a checkout under a symlinked path does.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=bootstrap-pnpm.sh
. "$here/bootstrap-pnpm.sh"

# link TARGET LINK: the helper of scripts/bootstrap.sh, which ensure_pnpm_link calls.
link() { [[ "$(readlink "$2" 2> /dev/null || true)" == "$1" ]] || ln -sfn "$1" "$2"; }

work="$(mktemp -d "${TMPDIR:-/var/tmp}/bootstrap-pnpm-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0

# bare: the two tools the function calls, and no pnpm.
bare="$work/bare"
mkdir -p "$bare"
ln -s "$(command -v readlink)" "$bare/readlink"
ln -s "$(command -v ln)" "$bare/ln"

# real is the canonical checkout, with a stub pnpm in a PATH directory of its own. alias is a symlink to real.
real="$work/real"
mkdir -p "$real/shim" "$real/tools/bin"
printf '#!/usr/bin/env bash\necho 9.9.9\n' > "$real/shim/pnpm"
chmod 755 "$real/shim/pnpm"
ln -s "$real" "$work/alias"
canon_bin="$real/tools/bin"
alias_bin="$work/alias/tools/bin"

# version_ok NAME: the pnpm in the alias bin directory runs and prints the stub version.
version_ok() {
  local out
  out="$("$alias_bin/pnpm" 2>&1)" || true
  if [[ $out == 9.9.9 ]]; then
    printf 'ok   %s\n' "$1"
  else
    printf 'FAIL %s: %s\n' "$1" "$out"
    failures=$((failures + 1))
  fi
}

# First run: PATH holds only the stub directory, so the link points at the stub.
(
  export PATH="$real/shim:$bare" BIN="$alias_bin"
  ensure_pnpm_link
)
version_ok "first run links the pnpm found on PATH"

# Second run: PATH holds the canonical bin directory first, so the pnpm on PATH is the link itself, spelled canonically.
(
  export PATH="$canon_bin:$real/shim:$bare" BIN="$alias_bin"
  ensure_pnpm_link
)
version_ok "second run with the canonical bin on PATH keeps pnpm working"

# The call: bootstrap.sh sources the link and calls ensure_pnpm_link on its own line. Without the call, step 4 never links
# pnpm, and the cases above would still pass, so this check is what fails.
bootstrap="$here/bootstrap.sh"
if grep -Fq '. "$ROOT/scripts/bootstrap-pnpm.sh"' "$bootstrap" && grep -Eq '^ensure_pnpm_link$' "$bootstrap"; then
  printf 'ok   bootstrap.sh sources the pnpm link and calls ensure_pnpm_link\n'
else
  printf 'FAIL bootstrap.sh does not call ensure_pnpm_link on its own line\n'
  failures=$((failures + 1))
fi

if ((failures > 0)); then
  printf 'bootstrap-pnpm test: %s failure(s)\n' "$failures" >&2
  exit 1
fi
printf 'bootstrap-pnpm test: all cases pass\n'
