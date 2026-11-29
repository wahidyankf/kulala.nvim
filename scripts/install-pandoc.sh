#!/usr/bin/env bash
# Installs the pinned pandoc release (PANDOC_VERSION and PANDOC_SHA256 in scripts/tool-pins.conf) for the docs-generated
# gate and the Vimdoc workflow. The tarball is unpacked into .tests/tools/pandoc, and .tests/tools/bin/pandoc links to
# it. Local developers may use their own pandoc of the same version. Idempotent: a present pinned build is left alone,
# and a cached tarball is reused once its checksum matches.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TESTS="$ROOT/.tests"
TOOLS="$TESTS/tools"
BIN="$TOOLS/bin"
DL="$TESTS/cache/downloads"
PANDOC_DIR="$TOOLS/pandoc"
PINS="$ROOT/scripts/tool-pins.conf"
export TMPDIR="${TMPDIR:-/var/tmp}"

log() { printf 'install-pandoc: %s\n' "$*"; }
die() { printf 'install-pandoc: %s\n' "$*" >&2; exit 1; }

set -a
# shellcheck source=tool-pins.conf
. "$PINS"
set +a

[[ "$(uname -m)" == "x86_64" ]] || die "only x86_64 Linux is pinned"
[[ -n ${PANDOC_VERSION:-} && -n ${PANDOC_SHA256:-} ]] || die "PANDOC_VERSION and PANDOC_SHA256 are not pinned"

mkdir -p "$BIN"

# The first line that the installed binary reports, for example 'pandoc 3.1.3'; empty when nothing is installed.
installed_version() {
  local out=""
  if [[ -x "$PANDOC_DIR/bin/pandoc" ]]; then
    out="$("$PANDOC_DIR/bin/pandoc" --version 2> /dev/null || true)"
  fi
  printf '%s\n' "${out%%$'\n'*}"
}

if [[ "$(installed_version)" == "pandoc $PANDOC_VERSION" ]]; then
  log "present: pandoc $PANDOC_VERSION in ${PANDOC_DIR#"$ROOT/"}"
else
  url="https://github.com/jgm/pandoc/releases/download/$PANDOC_VERSION/pandoc-$PANDOC_VERSION-linux-amd64.tar.gz"
  tarball="$DL/pandoc-linux-amd64-$PANDOC_VERSION.tar.gz"
  mkdir -p "$DL"
  if [[ ! -f $tarball ]] || ! printf '%s  %s\n' "$PANDOC_SHA256" "$tarball" | sha256sum -c --status; then
    log "downloading pandoc $PANDOC_VERSION"
    curl -fsSL --retry 3 -o "$tarball.part" "$url" || die "download failed: $url"
    printf '%s  %s\n' "$PANDOC_SHA256" "$tarball.part" | sha256sum -c --status || die "checksum mismatch: $url"
    mv "$tarball.part" "$tarball"
  fi
  staging="$TOOLS/pandoc.part"
  rm -rf "$staging"
  mkdir -p "$staging"
  tar -xzf "$tarball" -C "$staging" --strip-components=1 || die "extraction failed: $tarball"
  [[ -x "$staging/bin/pandoc" ]] || die "the tarball has no bin/pandoc"
  rm -rf "$PANDOC_DIR"
  mv "$staging" "$PANDOC_DIR"
  [[ "$(installed_version)" == "pandoc $PANDOC_VERSION" ]] || die "the installed binary is not pandoc $PANDOC_VERSION"
  log "installed pandoc $PANDOC_VERSION into ${PANDOC_DIR#"$ROOT/"}"
fi

ln -sfn ../pandoc/bin/pandoc "$BIN/pandoc"
log "linked ${BIN#"$ROOT/"}/pandoc"
