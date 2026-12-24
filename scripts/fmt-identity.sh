#!/usr/bin/env bash
# Prints the identity of the kulala-fmt build: a SHA-256 over the digests of the converter overlay manifest and the fmt
# submodule's package file, and the path and module ABI of the node that builds the native grammar, joined by newlines.
# lua/kulala/formatter/fmt.lua computes the same value with vim.fn.sha256, so the build that bootstrap makes and the
# build the plugin checks are one identity. Digests keep NUL bytes out of the strings that Neovim passes to vim.fn.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
node_bin="$(command -v node)"
node_abi="$(node -p 'process.versions.modules')"
manifest_digest="$(sha256sum "$ROOT/lua/kulala/formatter/fmt-overlay/manifest.json" | cut -d' ' -f1)"
package_digest="$(sha256sum "$ROOT/fmt/package.json" | cut -d' ' -f1)"
printf '%s\n%s\n%s\n%s' "$manifest_digest" "$package_digest" "$node_bin" "$node_abi" | sha256sum | cut -d' ' -f1
