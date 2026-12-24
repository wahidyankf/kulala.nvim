#!/usr/bin/env bash
# Prints the identity of the kulala-fmt build: a SHA-256 over the converter overlay manifest, the fmt submodule's package
# file, and the path of the node that builds the native grammar. lua/kulala/formatter/fmt.lua computes the same value with
# vim.fn.sha256 over the same bytes, so the build that bootstrap makes and the build the plugin checks are one identity.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
node_bin="$(command -v node)"
{
  cat "$ROOT/lua/kulala/formatter/fmt-overlay/manifest.json"
  printf '\0'
  cat "$ROOT/fmt/package.json"
  printf '\0'
  printf '%s' "$node_bin"
} | shasum -a 256 | cut -d' ' -f1
