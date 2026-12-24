#!/usr/bin/env bash

set -euo pipefail

cd docs && pnpm install --frozen-lockfile && pnpm run build
