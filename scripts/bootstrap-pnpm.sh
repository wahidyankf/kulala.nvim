#!/usr/bin/env bash
# Step 4 of scripts/bootstrap.sh, the pnpm link. bootstrap.sh sources this file and calls ensure_pnpm_link. The caller
# provides link and sets BIN, as bootstrap.sh does. scripts/bootstrap-pnpm.test.sh does the same and calls the function alone.

# ensure_pnpm_link: links the pnpm found on PATH to "$BIN/pnpm", so health finds it in the bin directory. The link takes
# the pnpm on PATH, which may be a mise shim; the shim finds its tool from the name it is run as, so the link keeps that
# name. A pnpm already on the bin path is this link, so it is left alone. The test is file identity, -ef: a bin directory
# spelled through a symlinked path differs in text from its canonical spelling while naming the same file.
ensure_pnpm_link() {
  local pnpm_path
  pnpm_path="$(command -v pnpm)"
  if [[ $pnpm_path -ef "$BIN/pnpm" ]]; then
    return 0
  fi
  link "$pnpm_path" "$BIN/pnpm"
}
