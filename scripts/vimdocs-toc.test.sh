#!/usr/bin/env bash
# Regression tests for the table of contents step: scripts/vimdocs.sh must fail when the builder fails, and
# scripts/pandoc/build-toc.lua must read the keys of a category in any order (contract C6, C8). Each case runs in a
# fixture tree under TMPDIR. The builder needs lua5.4 on PATH, and the test fails, rather than skipping, when it is
# missing. VIMDOCS_SCRIPT and BUILD_TOC_SCRIPT, when set, replace the scripts under test, so an earlier revision can be
# shown to fail.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/.." && pwd)"
vimdocs_script="${VIMDOCS_SCRIPT:-$repo/scripts/vimdocs.sh}"
builder="${BUILD_TOC_SCRIPT:-$repo/scripts/pandoc/build-toc.lua}"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
scratch="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/vimdocs-toc-test.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0
cases=0

if ! command -v lua5.4 > /dev/null 2>&1; then
  echo "FAIL lua5.4 is not on PATH: install it (apt-get install lua5.4) before running this test"
  echo "vimdocs-toc.test: 0 case(s), 1 failure(s)"
  exit 1
fi

# case 1: a builder that fails must fail vimdocs.sh, even when there is nothing else to convert.
tree="$scratch/vimdocs"
mkdir -p "$tree/scripts/pandoc" "$scratch/broken-bin"
cp "$vimdocs_script" "$tree/scripts/vimdocs.sh"
printf '#!/usr/bin/env bash\necho "build-toc: boom" >&2\nexit 3\n' > "$scratch/broken-bin/lua"
chmod 755 "$scratch/broken-bin/lua"
cases=$((cases + 1))
out="$(cd "$tree" && env PATH="$scratch/broken-bin:$PATH" GITHUB_ACTIONS=true bash scripts/vimdocs.sh 2>&1)"
got=$?
if [[ $got -eq 0 || $out != *"the table of contents could not be built"* ]]; then
  failures=$((failures + 1))
  printf 'FAIL a failing table of contents build fails the run: exit %d (%s)\n' "$got" "$out"
else
  printf 'ok a failing table of contents build fails the run\n'
fi

# fixture sidebars: the same two categories with the keys in two orders. The output must not depend on the order.
write_sidebars() {
  local dir=$1 order=$2
  mkdir -p "$dir/docs/docs"
  if [[ $order == label-first ]]; then
    cat > "$dir/docs/sidebars.ts" << 'SIDEBARS'
const sidebars = {
  defaultSidebar: [
    {
      label: 'Getting Started',
      description: 'Learn to start',
      items: ['getting-started/install', 'getting-started/requirements'],
    },
    {
      label: 'Usage',
      description: 'Use it',
      items: ['usage/basic-usage'],
    },
  ],
};
SIDEBARS
  else
    cat > "$dir/docs/sidebars.ts" << 'SIDEBARS'
const sidebars = {
  defaultSidebar: [
    {
      items: ['getting-started/install', 'getting-started/requirements'],
      description: 'Learn to start',
      label: 'Getting Started',
    },
    {
      items: ['usage/basic-usage'],
      description: 'Use it',
      label: 'Usage',
    },
  ],
};
SIDEBARS
  fi
}

# case 2 and 3: the builder writes the same table of contents whichever order the keys come in.
write_sidebars "$scratch/label-first" label-first
write_sidebars "$scratch/items-first" items-first
(cd "$scratch/label-first" && lua5.4 "$builder" > /dev/null 2>&1)
label_exit=$?
(cd "$scratch/items-first" && lua5.4 "$builder" > /dev/null 2>&1)
items_exit=$?
cases=$((cases + 1))
if [[ $label_exit -ne 0 || $items_exit -ne 0 ]]; then
  failures=$((failures + 1))
  printf 'FAIL the builder runs with label first (%d) and with items first (%d)\n' "$label_exit" "$items_exit"
else
  printf 'ok the builder runs with the keys in either order\n'
fi
cases=$((cases + 1))
if cmp -s "$scratch/label-first/docs/docs/index.md" "$scratch/items-first/docs/docs/index.md" \
  && grep -q '^### Getting Started - Learn to start' "$scratch/items-first/docs/docs/index.md"; then
  printf 'ok the table of contents does not depend on the key order\n'
else
  failures=$((failures + 1))
  printf 'FAIL the table of contents depends on the key order\n'
fi

if ((failures > 0)); then
  printf 'vimdocs-toc.test: %d of %d case(s) failed\n' "$failures" "$cases"
  exit 1
fi
printf 'vimdocs-toc.test: %d case(s) passed\n' "$cases"
