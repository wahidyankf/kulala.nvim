#!/usr/bin/env bash

set -euo pipefail

cd docs
pnpm install --frozen-lockfile
# The local HTML minifier must behave before the site is built with it.
node packages/html-minifier-swc/index.test.js
pnpm run build
