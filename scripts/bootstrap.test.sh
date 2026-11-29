#!/usr/bin/env bash
# Hermetic self-test for the xmllint step of scripts/bootstrap.sh (step 8), which is ensure_xmllint in
# scripts/bootstrap-xmllint.sh. The test sources that file and runs the function alone, on a PATH with stub apt-get and
# dpkg-deb and no other tool that could find a system xmllint. Nothing is downloaded and .tests/ is never touched: every
# path lies under a scratch directory under TMPDIR (default /var/tmp). The pinned version is read from
# scripts/tool-pins.conf, the file bootstrap.sh reads.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
lib="$here/bootstrap-xmllint.sh"
mkdir -p "${TMPDIR:-/var/tmp}/kn14"
work="$(mktemp -d "${TMPDIR:-/var/tmp}/kn14/bootstrap-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
cases=0
# A hook may export these, and they would point git at another repository.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE

set -a
# shellcheck source=tool-pins.conf
. "$here/tool-pins.conf"
set +a
pin=$LIBXML2_UTILS_VERSION
bash_bin="$(command -v bash)"
new="libxml2-utils_${pin}_amd64v3.deb"
old="libxml2-utils_${pin}_amd64.deb"
RC=0
OUT=""
EXTRA_PATH=""

# A PATH of coreutils only: the step may use these, and no xmllint is among them.
bare="$work/bare-bin"
mkdir -p "$bare"
for tool in cat chmod dirname ln mkdir mktemp mv readlink rm; do
  ln -s "$(command -v "$tool")" "$bare/$tool"
done
# The stubs start with '#!/usr/bin/env bash', which looks bash up on this PATH.
ln -s "$bash_bin" "$bare/bash"

# write_stubs DIR: a stub apt-get and a stub dpkg-deb. apt-get logs each call to STUB_APT_LOG and, for 'download
# PKG=VER', writes each file named in STUB_APT_NAMES into the working directory as a control stanza. dpkg-deb reads
# that stanza, and fails for a missing file the way the real one does. Its calls go to STUB_DPKG_LOG.
write_stubs() {
  mkdir -p "$1"
  cat > "$1/apt-get" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_APT_LOG"
[[ ${1:-} == download && -n ${2:-} ]] || exit 2
ver=${2#*=}
read -ra names <<< "${STUB_APT_NAMES:-}"
for f in "${names[@]}"; do
  printf 'Package: %s\nVersion: %s\n' "${STUB_DEB_PACKAGE:-libxml2-utils}" "${STUB_DEB_VERSION:-$ver}" > "$f"
done
STUB
  cat > "$1/dpkg-deb" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_DPKG_LOG:-/dev/null}"
mode=$1
file=$2
if [[ ! -f $file ]]; then
  printf "dpkg-deb: error: failed to read archive '%s': No such file or directory\n" "$file" >&2
  exit 2
fi
if [[ $mode == -f ]]; then
  shift 2
  while IFS= read -r line; do
    for field in "$@"; do
      case $line in
      "$field: "*) printf '%s\n' "$line" ;;
      esac
    done
  done < "$file"
  exit 0
fi
if [[ $mode == -x ]]; then
  mkdir -p "$3/usr/bin"
  printf '#!/usr/bin/env bash\n' > "$3/usr/bin/xmllint"
  chmod +x "$3/usr/bin/xmllint"
  exit 0
fi
exit 2
STUB
  chmod 755 "$1/apt-get" "$1/dpkg-deb"
}

# The driver: the helpers bootstrap.sh defines, then the step. It runs with set -euo pipefail, as bootstrap.sh does.
driver="$work/driver.sh"
cat > "$driver" <<'DRIVER'
set -euo pipefail
log() { printf 'bootstrap: %s\n' "$*"; }
die() { printf 'bootstrap: %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" > /dev/null 2>&1 || die "required tool not found on PATH: $1"; }
link() { [[ "$(readlink "$2" 2> /dev/null || true)" == "$1" ]] || ln -sfn "$1" "$2"; }
. "$LIB"
ensure_xmllint
DRIVER

# run_ensure NAME [VAR=VALUE...]: one run of the step in the scratch tree $work/NAME, which is reused when it exists,
# so a second call is a second run. Sets RC and OUT (stdout and stderr). The stub logs are emptied first.
run_ensure() {
  local dir="$work/$1" path
  shift
  mkdir -p "$dir/tools" "$dir/bin" "$dir/dl"
  write_stubs "$dir/stubs"
  path="${EXTRA_PATH:+$EXTRA_PATH:}$dir/stubs:$bare"
  : > "$dir/apt.log"
  : > "$dir/dpkg.log"
  RC=0
  OUT="$(env -i PATH="$path" TMPDIR="$dir" LIB="$lib" BIN="$dir/bin" TOOLS="$dir/tools" DL="$dir/dl" \
    LIBXML2_UTILS_VERSION="$pin" STUB_APT_LOG="$dir/apt.log" STUB_DPKG_LOG="$dir/dpkg.log" \
    "$@" "$bash_bin" "$driver" 2>&1)" || RC=$?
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

# extracted_ok DIR: the xmllint is unpacked under DIR's tools tree, and bin/xmllint links to it.
extracted_ok() {
  local want="$1/tools/libxml2-utils-$pin/usr/bin/xmllint" problems=""
  [[ -x $want ]] || problems+=" no executable xmllint unpacked at $want;"
  [[ "$(readlink "$1/bin/xmllint" 2> /dev/null || true)" == "$want" ]] || problems+=" bin/xmllint does not link to it;"
  printf '%s' "$problems"
}

# no_download_ok DIR: the stub apt-get was never called in the last run.
no_download_ok() {
  [[ -z "$(cat "$1/apt.log")" ]] || printf ' apt-get was called: %s;' "$(tr '\n' ' ' < "$1/apt.log")"
}

# no_unpack_ok DIR: the stub dpkg-deb was never called in the last run.
no_unpack_ok() {
  [[ -z "$(cat "$1/dpkg.log")" ]] || printf ' dpkg-deb was called: %s;' "$(tr '\n' ' ' < "$1/dpkg.log")"
}

# not_extracted_ok DIR: a failed run leaves neither an unpacked xmllint nor a bin/xmllint link.
not_extracted_ok() {
  [[ ! -e "$1/tools/libxml2-utils-$pin/usr/bin/xmllint" ]] || printf ' an xmllint was unpacked anyway;'
  [[ ! -e "$1/bin/xmllint" ]] || printf ' bin/xmllint was linked anyway;'
}

# Case 1: apt-get saves the file under the variant name (amd64v3), which the old script did not predict.
run_ensure new-name STUB_APT_NAMES="$new"
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
problems+="$(extracted_ok "$work/new-name")"
finish "a download saved under the variant name is verified, unpacked and linked" "$problems"

# Case 2: apt-get saves the file under the plain amd64 name.
run_ensure old-name STUB_APT_NAMES="$old"
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
problems+="$(extracted_ok "$work/old-name")"
finish "a download saved under the amd64 name is verified, unpacked and linked" "$problems"

# Case 3: the downloaded package reports another version than the pin, so the step fails and names both versions.
run_ensure wrong-version STUB_APT_NAMES="$new" STUB_DEB_VERSION=2.14.0+dfsg-1
problems=""
((RC == 1)) || problems+=" exit $RC, want 1;"
[[ $OUT == *"2.14.0+dfsg-1"* && $OUT == *"$pin"* ]] || problems+=" output does not name both versions: ${OUT//$'\n'/ };"
problems+="$(not_extracted_ok "$work/wrong-version")"
finish "a version other than the pin fails and names both versions" "$problems"

# Case 4a: apt-get saves nothing.
run_ensure no-file STUB_APT_NAMES=""
problems=""
((RC == 1)) || problems+=" exit $RC, want 1;"
[[ $OUT == *"0 .deb"* ]] || problems+=" output does not say that no .deb was saved: ${OUT//$'\n'/ };"
problems+="$(not_extracted_ok "$work/no-file")"
finish "a download that saves no .deb fails with a clear message" "$problems"

# Case 4b: apt-get saves two files, so the step cannot tell which one is the package.
run_ensure two-files STUB_APT_NAMES="$new $old"
problems=""
((RC == 1)) || problems+=" exit $RC, want 1;"
[[ $OUT == *"2 .deb"* ]] || problems+=" output does not say that two .deb files were saved: ${OUT//$'\n'/ };"
problems+="$(not_extracted_ok "$work/two-files")"
finish "a download that saves two .deb files fails with a clear message" "$problems"

# Case 4c: the file is another package, so the step refuses it.
run_ensure other-package STUB_APT_NAMES="$new" STUB_DEB_PACKAGE=libc6
problems=""
((RC == 1)) || problems+=" exit $RC, want 1;"
[[ $OUT == *"libc6"* ]] || problems+=" output does not name the wrong package: ${OUT//$'\n'/ };"
problems+="$(not_extracted_ok "$work/other-package")"
finish "a download of another package fails" "$problems"

# Case 5: a second run, with the package unpacked, downloads nothing.
run_ensure new-name STUB_APT_NAMES="$new"
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
problems+="$(no_download_ok "$work/new-name")"
problems+="$(extracted_ok "$work/new-name")"
finish "a second run with the package unpacked downloads nothing" "$problems"

# Case 6: the verified .deb is still cached but the unpacked tree is gone: it is unpacked again, and nothing is fetched.
rm -rf "$work/new-name/tools/libxml2-utils-$pin"
run_ensure new-name STUB_APT_NAMES=""
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
problems+="$(no_download_ok "$work/new-name")"
problems+="$(extracted_ok "$work/new-name")"
finish "a cached verified .deb is unpacked again without a download" "$problems"

# Case 7: a system xmllint on PATH is linked, and nothing is downloaded.
mkdir -p "$work/system-bin"
printf '#!/usr/bin/env bash\nexit 0\n' > "$work/system-bin/xmllint"
chmod 755 "$work/system-bin/xmllint"
EXTRA_PATH="$work/system-bin"
run_ensure system STUB_APT_NAMES=""
EXTRA_PATH=""
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
[[ "$(readlink "$work/system/bin/xmllint" 2> /dev/null || true)" == "$work/system-bin/xmllint" ]] ||
  problems+=" bin/xmllint does not link to the system xmllint;"
problems+="$(no_download_ok "$work/system")"
finish "a system xmllint on PATH is linked and nothing is downloaded" "$problems"

# Case 8: a cached .deb that fails the pinned-version check is refused, never used.
mkdir -p "$work/cached-wrong/dl/apt"
printf 'Package: libxml2-utils\nVersion: 0.0-stale\n' > "$work/cached-wrong/dl/apt/$old"
run_ensure cached-wrong STUB_APT_NAMES=""
problems=""
((RC == 1)) || problems+=" exit $RC, want 1;"
[[ $OUT == *"0.0-stale"* ]] || problems+=" output does not name the cached version: ${OUT//$'\n'/ };"
problems+="$(no_download_ok "$work/cached-wrong")"
problems+="$(not_extracted_ok "$work/cached-wrong")"
finish "a cached .deb of another version is refused, not used" "$problems"

# Case 9: a planted unpacked xmllint with no cached .deb is used as is: linked, with no download and no unpack.
planted="$work/planted"
mkdir -p "$planted/tools/libxml2-utils-$pin/usr/bin"
printf '#!/usr/bin/env bash\nexit 0\n' > "$planted/tools/libxml2-utils-$pin/usr/bin/xmllint"
chmod 755 "$planted/tools/libxml2-utils-$pin/usr/bin/xmllint"
run_ensure planted STUB_APT_NAMES=""
problems=""
((RC == 0)) || problems+=" exit $RC, want 0: ${OUT//$'\n'/ };"
problems+="$(extracted_ok "$work/planted")"
problems+="$(no_download_ok "$work/planted")"
problems+="$(no_unpack_ok "$work/planted")"
finish "a planted unpacked xmllint is used as is, with no download and no unpack" "$problems"

printf 'bootstrap.test: %d case(s), %d failure(s)\n' "$cases" "$failures"
[[ $failures -eq 0 ]]
