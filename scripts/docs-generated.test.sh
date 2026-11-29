#!/usr/bin/env bash
# Red and green cases for scripts/docs-generated.sh with an injected generator (DOCS_GENERATOR), so the cases need
# neither pandoc nor lua: equal docs pass; a stale, a new, or a dropped doc/*.txt fails and names the file; a failing
# generator exits 2; the run leaves the working tree unchanged. The missing-tool cases run the default generator with a
# PATH that lacks pandoc or lua5.4, and each must exit 2. Fixtures are git repositories built under TMPDIR (default
# /var/tmp) and removed on exit.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="$here/docs-generated.sh"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/docs-generated-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
bash_bin="$(command -v bash)"
dirname_bin="$(command -v dirname)"
failures=0
cases=0

# fixture NAME: a git repository under $work/NAME with NOTES.md and its committed help file doc/kulala.notes.txt.
# The caller may change the files afterwards and then calls track. Sets FIX to the repository path.
fixture() {
  FIX="$work/$1"
  mkdir -p "$FIX/doc"
  printf 'Notes line one.\n' > "$FIX/NOTES.md"
  printf 'Notes line one.\n' > "$FIX/doc/kulala.notes.txt"
  git -C "$FIX" init -q
  track
}

# track: adds every file of the fixture to its index, so that ls-files lists it.
track() {
  git -C "$FIX" add -A
}

# check LABEL GENERATOR WANT_EXIT [TEXT...]: runs the checker on the fixture with GENERATOR as DOCS_GENERATOR, and
# compares the exit status. Each TEXT must appear in the output; a TEXT that starts with '!' must not.
check() {
  local label=$1 gen=$2 want=$3 out rc=0 text ok=1
  shift 3
  cases=$((cases + 1))
  out="$(DOCS_ROOT="$FIX" DOCS_GENERATOR="$gen" "$bash_bin" "$checker" 2>&1)" || rc=$?
  ((rc == want)) || ok=0
  for text in "$@"; do
    if [[ $text == '!'* ]]; then
      [[ $out != *"${text#!}"* ]] || ok=0
    else
      [[ $out == *"$text"* ]] || ok=0
    fi
  done
  if ((ok)); then
    echo "ok   $label (exit $rc)"
  else
    echo "FAIL $label: exit $rc, wanted $want; the output must contain: $*"
    printf '%s\n' "$out" | sed 's/^/     | /'
    failures=$((failures + 1))
  fi
}

# missing LABEL DIR TOOL: runs the default generator (DOCS_GENERATOR unset) with PATH set to DIR, which lacks TOOL.
# Wants exit 2 and the name of TOOL in the output.
missing() {
  local label=$1 dir=$2 tool=$3 out rc=0
  cases=$((cases + 1))
  out="$(env -u DOCS_GENERATOR DOCS_ROOT="$FIX" PATH="$dir" "$bash_bin" "$checker" 2>&1)" || rc=$?
  if ((rc == 2)) && [[ $out == *"$tool"* ]]; then
    echo "ok   $label (exit 2)"
  else
    echo "FAIL $label: exit $rc, wanted 2 and '$tool' in the output"
    printf '%s\n' "$out" | sed 's/^/     | /'
    failures=$((failures + 1))
  fi
}

COPY='mkdir -p doc && cp NOTES.md doc/kulala.notes.txt'

# ---- the comparison of the generated doc/*.txt with the committed ones -----------------------------------------
fixture equal
check "equal docs pass" "$COPY" 0 "clean"

fixture stale
printf 'Old text.\n' > "$FIX/doc/kulala.notes.txt"
check "a stale doc fails and names the file" "$COPY" 1 \
  "doc/kulala.notes.txt" "run bash scripts/vimdocs.sh and commit doc/" "!Old text." "!Notes line one."
if [[ $(cat "$FIX/doc/kulala.notes.txt") == "Old text." ]]; then
  cases=$((cases + 1)); echo "ok   the run leaves the committed doc unchanged"
else
  cases=$((cases + 1)); echo "FAIL the run changed the committed doc"; failures=$((failures + 1))
fi

fixture new
check "a generated file that is not committed fails" \
  'mkdir -p doc && cp NOTES.md doc/kulala.notes.txt && cp NOTES.md doc/kulala.extra.txt' 1 \
  "doc/kulala.extra.txt" "not committed"

fixture dropped
printf 'Gone.\n' > "$FIX/doc/kulala.gone.txt"
track
check "a committed doc the generator drops fails" "$COPY" 1 "doc/kulala.gone.txt" "not generated"

fixture orphan
printf 'Gone.\n' > "$FIX/doc/kulala.gone.txt"
track
rm "$FIX/doc/kulala.gone.txt"
check "a tracked doc the generator drops, deleted from the tree, passes" "$COPY" 0 "clean"

fixture deleted
rm "$FIX/doc/kulala.notes.txt"
check "a tracked doc deleted from the tree but still generated fails" "$COPY" 1 \
  "doc/kulala.notes.txt" "not committed"

# ---- the generator itself -----------------------------------------------------------------------------------
fixture failing
check "a failing generator exits 2" 'echo broken >&2; exit 3' 2 "the generator failed"

fixture silent
check "a generator that writes no doc file exits 2" 'true' 2 "wrote no doc/*.txt"

# ---- missing tools on the default generator: each must fail loudly ------------------------------------------
mkdir -p "$work/nopandoc" "$work/nolua"
ln -s "$dirname_bin" "$work/nopandoc/dirname"
ln -s "$dirname_bin" "$work/nolua/dirname"
printf '#!/usr/bin/env bash\nexit 0\n' > "$work/nolua/pandoc"
chmod 755 "$work/nolua/pandoc"
fixture tools
missing "a missing pandoc exits 2 on the default generator" "$work/nopandoc" pandoc
missing "a missing lua5.4 exits 2 on the default generator" "$work/nolua" lua5.4

echo "docs-generated.test: $cases case(s), $failures failure(s)"
((failures == 0))
