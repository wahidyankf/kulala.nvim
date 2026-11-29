#!/usr/bin/env bash
# Red and green cases for the two stdin filters scripts/vimdocs.sh runs through lua5.4: include-imports.lua and
# normalize-code-blocks.lua. Each case runs the filter under timeout, so a filter that never ends fails with exit 124
# instead of hanging the job. Fixtures are built under TMPDIR (default /var/tmp) and removed on exit. The test needs
# lua5.4 on PATH and fails, rather than skipping, when it is missing. The vimdocs.sh cases run the real script in a
# tiny tree against a pandoc double, so a page that fails to convert must make the run fail.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/.." && pwd)"
pandoc_dir="$repo/scripts/pandoc"
scratch="$(mktemp -d "${TMPDIR:-/var/tmp}/vimdocs-test.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

failures=0
cases=0

if ! command -v lua5.4 > /dev/null 2>&1; then
  echo "FAIL lua5.4 is not on PATH: install it (apt-get install lua5.4) before running this test"
  echo "vimdocs.test: 0 case(s), 1 failure(s)"
  exit 1
fi

# fixture: a docs tree under $scratch/site with one imported request and one .mdx page that imports it.
fixture() {
  local site="$scratch/site"
  mkdir -p "$site/docs/static/import/demo" "$site/docs/docs/usage"
  printf 'GET https://example.com/get\nAccept: application/json\n' > "$site/docs/static/import/demo/1.basic.http"
  printf '%s\n' \
    'Intro prose line.' \
    'import demo_1 from "!!raw-loader!../../static/import/demo/1.basic.http";' \
    'Prose after the import.' \
    '<CodeBlock language="http" title="1. basic.http">{demo_1}</CodeBlock>' \
    'Closing prose.' > "$site/docs/docs/usage/demos.mdx"
  FIX="$site"
}

# run_filter NAME FILTER INPUT EXPECTED: runs FILTER under lua5.4 and timeout 20 from the fixture directory, with
# INPUT on stdin, and compares stdout with EXPECTED exactly.
run_filter() {
  local name=$1 filter=$2 input=$3 expected=$4 rc=0
  cases=$((cases + 1))
  (cd "$FIX" && timeout 20 lua5.4 "$filter" < "$input" > "$scratch/out" 2> "$scratch/err") || rc=$?
  if ((rc != 0)); then
    echo "FAIL $name: wanted exit 0, got exit $rc$([[ $rc == 124 ]] && echo ' (timed out)')"
    head -c 400 "$scratch/err"
    failures=$((failures + 1))
    return
  fi
  if diff -u "$expected" "$scratch/out" > "$scratch/diff"; then
    echo "ok   $name"
  else
    echo "FAIL $name: output differs from the expected text"
    cat "$scratch/diff"
    failures=$((failures + 1))
  fi
}

fixture
printf '%s\n' \
  'Intro prose line.' \
  'Prose after the import.' \
  '1.basic.http' \
  '```http' \
  'GET https://example.com/get' \
  'Accept: application/json' \
  '' \
  '```' \
  'Closing prose.' \
  '' > "$scratch/include-imports.want"
run_filter "include-imports replaces the import and the code block" \
  "$pandoc_dir/include-imports.lua" "$FIX/docs/docs/usage/demos.mdx" "$scratch/include-imports.want"

printf '%s\n' \
  'Before.' \
  '' \
  '```http 1.basic.http' \
  'GET https://example.com/get' \
  '```' \
  '' \
  'After.' > "$scratch/normalize.in"
printf '%s\n' \
  'Before.' \
  '' \
  ' 1.basic.http' \
  '```http' \
  'GET https://example.com/get' \
  '```' \
  '' \
  'After.' > "$scratch/normalize.want"
run_filter "normalize-code-blocks moves the file name above the fence" \
  "$pandoc_dir/normalize-code-blocks.lua" "$scratch/normalize.in" "$scratch/normalize.want"

# run_vimdocs NAME BODY EXPECT: builds a tiny docs tree under $scratch/tree, puts a 'pandoc' double first on PATH,
# runs the real scripts/vimdocs.sh in that tree with GITHUB_ACTIONS=true, and compares its exit status with EXPECT
# (zero or nonzero). The double stands in for the tool that converts each page, so the case proves that a failed
# conversion makes vimdocs.sh exit non-zero. The real pandoc is never called. BODY is the text of the double.
run_vimdocs() {
  local name=$1 body=$2 expect=$3 rc=0 tree="$scratch/tree" bin="$scratch/bin"
  cases=$((cases + 1))
  rm -rf "$tree" "$bin"
  mkdir -p "$tree/docs/docs" "$tree/doc" "$tree/scripts" "$bin"
  cp -r "$repo/scripts/pandoc" "$tree/scripts/"
  printf '# Page\n\nText.\n' > "$tree/docs/docs/page.md"
  printf '# Readme\n\nText.\n' > "$tree/README.md"
  printf '# News\n\nText.\n' > "$tree/NEWS.md"
  printf '#!/usr/bin/env bash\n%s\n' "$body" > "$bin/pandoc"
  chmod +x "$bin/pandoc"
  # The filters need lua 5.4, so the script's bare lua resolves to it, as docs-generated.sh arranges.
  ln -s "$(command -v lua5.4)" "$bin/lua"
  (cd "$tree" && GITHUB_ACTIONS=true PATH="$bin:$PATH" bash "$repo/scripts/vimdocs.sh") \
    > "$scratch/vimdocs.log" 2>&1 || rc=$?
  if [[ $expect == zero ]] && ((rc == 0)); then
    echo "ok   $name"
  elif [[ $expect == nonzero ]] && ((rc != 0)); then
    echo "ok   $name"
  else
    echo "FAIL $name: wanted exit $expect, got exit $rc"
    tail -n 8 "$scratch/vimdocs.log"
    failures=$((failures + 1))
  fi
}

run_vimdocs "vimdocs exits non-zero when pandoc fails on a page" 'exit 1' nonzero
run_vimdocs "vimdocs exits zero when pandoc writes every page" \
  'out=""
while (($# > 0)); do
  if [[ $1 == -o ]]; then out=$2; fi
  shift
done
mkdir -p "$(dirname "$out")"
printf "stub help\n" > "$out"
exit 0' zero

echo "vimdocs.test: $cases case(s), $failures failure(s)"
((failures == 0))
