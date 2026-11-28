#!/usr/bin/env bash
# Installs the pinned Neovim release (NEOVIM_VERSION and NEOVIM_SHA256 in scripts/tool-pins.conf) for the hosted
# pull-request workflow. The tarball is unpacked into .tests/tools/nvim, and .tests/tools/bin/nvim links to it. Local
# developers use their own Neovim and do not need this script. Idempotent: a present pinned build is left alone, and a
# cached tarball is reused once its checksum matches.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TESTS="$ROOT/.tests"
TOOLS="$TESTS/tools"
BIN="$TOOLS/bin"
DL="$TESTS/cache/downloads"
NVIM_DIR="$TOOLS/nvim"
PINS="$ROOT/scripts/tool-pins.conf"
export TMPDIR="${TMPDIR:-/var/tmp}"

log() { printf 'install-neovim: %s\n' "$*"; }
die() { printf 'install-neovim: %s\n' "$*" >&2; exit 1; }

set -a
# shellcheck source=tool-pins.conf
. "$PINS"
set +a

[[ "$(uname -m)" == "x86_64" ]] || die "only x86_64 Linux is pinned"
[[ -n ${NEOVIM_VERSION:-} && -n ${NEOVIM_SHA256:-} ]] || die "NEOVIM_VERSION and NEOVIM_SHA256 are not pinned"

mkdir -p "$BIN"

# The first line that the installed binary reports, for example 'NVIM v0.11.7'; empty when nothing is installed.
installed_version() {
  local out=""
  if [[ -x "$NVIM_DIR/bin/nvim" ]]; then
    out="$("$NVIM_DIR/bin/nvim" --version 2> /dev/null || true)"
  fi
  printf '%s\n' "${out%%$'\n'*}"
}

if [[ "$(installed_version)" == "NVIM v$NEOVIM_VERSION" ]]; then
  log "present: Neovim $NEOVIM_VERSION in ${NVIM_DIR#"$ROOT/"}"
else
  url="https://github.com/neovim/neovim/releases/download/v$NEOVIM_VERSION/nvim-linux-x86_64.tar.gz"
  tarball="$DL/nvim-linux-x86_64-$NEOVIM_VERSION.tar.gz"
  mkdir -p "$DL"
  if [[ ! -f $tarball ]] || ! printf '%s  %s\n' "$NEOVIM_SHA256" "$tarball" | sha256sum -c --status; then
    log "downloading Neovim $NEOVIM_VERSION"
    curl -fsSL --retry 3 -o "$tarball.part" "$url" || die "download failed: $url"
    printf '%s  %s\n' "$NEOVIM_SHA256" "$tarball.part" | sha256sum -c --status || die "checksum mismatch: $url"
    mv "$tarball.part" "$tarball"
  fi
  staging="$TOOLS/nvim.part"
  rm -rf "$staging"
  mkdir -p "$staging"
  tar -xzf "$tarball" -C "$staging" --strip-components=1 || die "extraction failed: $tarball"
  [[ -x "$staging/bin/nvim" ]] || die "the tarball has no bin/nvim"
  rm -rf "$NVIM_DIR"
  mv "$staging" "$NVIM_DIR"
  [[ "$(installed_version)" == "NVIM v$NEOVIM_VERSION" ]] || die "the installed binary is not Neovim $NEOVIM_VERSION"
  log "installed Neovim $NEOVIM_VERSION into ${NVIM_DIR#"$ROOT/"}"
fi

ln -sfn ../nvim/bin/nvim "$BIN/nvim"
log "linked ${BIN#"$ROOT/"}/nvim"
