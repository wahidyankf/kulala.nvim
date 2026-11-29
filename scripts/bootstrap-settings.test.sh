#!/usr/bin/env bash
# Hermetic self-test for the plugin settings of scripts/bootstrap.sh (step 9): setting_get, setting_set and
# ensure_parser_version_record, which scripts/bootstrap-settings.sh defines. The test sources that file and runs the
# functions alone, on a PATH that holds only node and two coreutils. Nothing is downloaded and .tests/ is never touched:
# every path lies under a scratch directory under TMPDIR (default /var/tmp).
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
lib="$here/bootstrap-settings.sh"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/bootstrap-settings-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0
# A hook may export these, and they would point git at another repository.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE

bash_bin="$(command -v bash)"
node_bin="$(command -v node)" || {
  echo "bootstrap-settings.test: node is not on PATH" >&2
  exit 1
}
SETTINGS_REL="tests/state/nvim/kulala/settings.json"
RC=0
OUT=""
GRC=0
GOUT=""

# A PATH of node and two coreutils only: the step uses node, and mkdir and dirname for the settings directory.
bare="$work/bare-bin"
mkdir -p "$bare"
for tool in dirname mkdir; do
  ln -s "$(command -v "$tool")" "$bare/$tool"
done
ln -s "$node_bin" "$bare/node"

# The driver: the caller's log and die, then the step. It runs with set -euo pipefail, as bootstrap.sh does.
driver="$work/driver.sh"
cat > "$driver" <<'DRIVER'
set -euo pipefail
log() { printf 'bootstrap: %s\n' "$*"; }
die() { printf 'bootstrap: %s\n' "$*" >&2; exit 1; }
. "$LIB"
ensure_parser_version_record
DRIVER

# run_step DIR: one run of the step on the fake root DIR/root, with the settings file DIR/tests/state/... Sets RC and OUT.
run_step() {
  RC=0
  OUT="$(env -i PATH="$bare" ROOT="$1/root" SETTINGS="$1/$SETTINGS_REL" LIB="$lib" "$bash_bin" "$driver" 2>&1)" || RC=$?
}

# The getter's driver: it prints setting_get for the key in KEY.
get_driver="$work/get-driver.sh"
cat > "$get_driver" <<'GETTER'
set -euo pipefail
. "$LIB"
setting_get "$KEY"
GETTER

# get_key DIR KEY: runs setting_get for KEY on DIR's settings file. Sets GRC and GOUT.
get_key() {
  GRC=0
  GOUT="$(env -i PATH="$bare" SETTINGS="$1/$SETTINGS_REL" LIB="$lib" KEY="$2" "$bash_bin" "$get_driver" 2>&1)" || GRC=$?
}

# finish LABEL PROBLEMS: counts one case and prints its verdict; PROBLEMS, when not empty, lists what failed.
finish() {
  cases=$((cases + 1))
  if [[ -z $2 ]]; then
    printf 'ok   %s\n' "$1"
  else
    failures=$((failures + 1))
    printf 'FAIL %s:%s\n' "$1" "$2"
  fi
}

# write_settings DIR CONTENT: DIR's settings file, with its directory, holds CONTENT and no newline.
write_settings() {
  mkdir -p "$(dirname "$1/$SETTINGS_REL")"
  printf '%s' "$2" > "$1/$SETTINGS_REL"
}

# write_tree_json DIR CONTENT: the fake root's lua/tree-sitter/tree-sitter.json holds CONTENT and a newline.
write_tree_json() {
  mkdir -p "$1/root/lua/tree-sitter"
  printf '%s\n' "$2" > "$1/root/lua/tree-sitter/tree-sitter.json"
}

# json_is FILE JSON: FILE parses to the same value as JSON, key order aside. Exits 1 when it does not, or cannot be read.
json_is() {
  node -e 'const assert = require("assert"); try { assert.deepStrictEqual(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")), JSON.parse(process.argv[2])) } catch (e) { process.exit(1) }' "$1" "$2"
}

# refused_case NAME LABEL MODE CONTENT: the step fails with the message and leaves a stale record alone. MODE is missing
# when tree-sitter.json does not exist, and content when it holds CONTENT.
refused_case() {
  local dir="$work/$1" problems=""
  mkdir -p "$dir/root/lua/tree-sitter"
  [[ $3 == missing ]] || printf '%s\n' "$4" > "$dir/root/lua/tree-sitter/tree-sitter.json"
  write_settings "$dir" '{"parser_ver": "0.1.0"}'
  cp "$dir/$SETTINGS_REL" "$dir/before.json"
  run_step "$dir"
  ((RC == 1)) || problems+=" exit $RC, want 1;"
  [[ $OUT == *"cannot read metadata.version"* ]] || problems+=" output does not say the version cannot be read: ${OUT//$'\n'/ };"
  cmp -s "$dir/$SETTINGS_REL" "$dir/before.json" || problems+=" settings file changed;"
  finish "$2" "$problems"
}

# Case 1: no settings file yet: the step creates it, with its directory, holding only parser_ver.
dir="$work/missing"
write_tree_json "$dir" '{"metadata": {"version": "0.2.2"}}'
run_step "$dir"
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
json_is "$dir/$SETTINGS_REL" '{"parser_ver": "0.2.2"}' || problems+=" settings are not {parser_ver: 0.2.2};"
[[ $OUT == *"recorded parser_ver 0.2.2"* ]] || problems+=" no log line names the record: ${OUT//$'\n'/ };"
finish "a missing settings file gets the parser version record" "$problems"

# Case 2: the other keys of an existing settings file are kept.
dir="$work/keeps-keys"
write_tree_json "$dir" '{"metadata": {"version": "0.2.2"}}'
write_settings "$dir" '{"js_build_ver_local": "1.1.2", "fmt_build_ver_local": "2.10.0"}'
run_step "$dir"
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
json_is "$dir/$SETTINGS_REL" '{"js_build_ver_local": "1.1.2", "fmt_build_ver_local": "2.10.0", "parser_ver": "0.2.2"}' ||
  problems+=" the other keys are not kept, or parser_ver is wrong;"
finish "the other settings keys are kept when the record is added" "$problems"

# Case 3: a stale parser_ver is replaced, and the other keys stay.
dir="$work/stale"
write_tree_json "$dir" '{"metadata": {"version": "0.2.2"}}'
write_settings "$dir" '{"parser_ver": "0.1.0", "js_build_ver_local": "1.1.2"}'
run_step "$dir"
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
json_is "$dir/$SETTINGS_REL" '{"parser_ver": "0.2.2", "js_build_ver_local": "1.1.2"}' ||
  problems+=" stale parser_ver was not replaced with 0.2.2, or other keys changed;"
finish "a stale parser_ver is replaced" "$problems"

# Case 4: an equal parser_ver changes nothing: the file is byte-identical and its mtime is unchanged.
dir="$work/equal"
write_tree_json "$dir" '{"metadata": {"version": "0.2.2"}}'
write_settings "$dir" '{"js_build_ver_local": "1.1.2", "parser_ver": "0.2.2"}'
touch -d '2001-01-01 00:00:00 UTC' "$dir/$SETTINGS_REL"
cp "$dir/$SETTINGS_REL" "$dir/before.json"
before_mtime="$(stat -c %Y "$dir/$SETTINGS_REL")"
run_step "$dir"
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
cmp -s "$dir/$SETTINGS_REL" "$dir/before.json" || problems+=" settings file is not byte-identical;"
[[ "$(stat -c %Y "$dir/$SETTINGS_REL")" == "$before_mtime" ]] || problems+=" settings file was rewritten (mtime changed);"
[[ $OUT == *"present: "* ]] || problems+=" no present log line: ${OUT//$'\n'/ };"
finish "an equal parser_ver leaves the settings file byte-identical" "$problems"

# Case 5: a tree-sitter.json that cannot give the version fails with the message, and the settings file stays as it was.
refused_case refused-missing "a missing tree-sitter.json fails with the message" missing ""
refused_case refused-invalid "a tree-sitter.json that is not JSON fails with the message" content '{"metadata": '
refused_case refused-no-version "a tree-sitter.json without metadata.version fails with the message" content \
  '{"metadata": {"description": "x"}}'
refused_case refused-empty-version "an empty metadata.version fails with the message" content '{"metadata": {"version": ""}}'

# Case 6: setting_get prints nothing for a missing key, and nothing when there is no settings file.
dir="$work/get-missing-key"
write_settings "$dir" '{"js_build_ver_local": "1.1.2"}'
get_key "$dir" parser_ver
problems=""
((GRC == 0)) || problems+=" exit $GRC, want 0: ${GOUT//$'\n'/ };"
[[ -z $GOUT ]] || problems+=" prints '$GOUT' for a missing key;"
get_key "$work/get-no-file" parser_ver
((GRC == 0)) || problems+=" no file: exit $GRC, want 0;"
[[ -z $GOUT ]] || problems+=" no file: prints '$GOUT';"
finish "setting_get of a missing key or a missing file prints nothing" "$problems"

# Case 7: setting_get prints the value of a present key.
write_settings "$work/get-present" '{"parser_ver": "0.2.2"}'
get_key "$work/get-present" parser_ver
problems=""
((GRC == 0)) || problems+=" exit $GRC, want 0;"
[[ $GOUT == "0.2.2" ]] || problems+=" prints '$GOUT', want 0.2.2;"
finish "setting_get of a present key prints its value" "$problems"

printf 'bootstrap-settings.test: %d case(s), %d failure(s)\n' "$cases" "$failures"
[[ $failures -eq 0 ]]
