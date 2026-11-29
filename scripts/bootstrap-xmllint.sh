#!/usr/bin/env bash
# Step 8 of scripts/bootstrap.sh: xmllint. bootstrap.sh sources this file and calls ensure_xmllint; scripts/bootstrap.test.sh
# sources it and calls ensure_xmllint alone. The caller provides log, die, need and link, and sets BIN, TOOLS, DL and
# LIBXML2_UTILS_VERSION.

# xmllint_verify DEB: DEB must be the package libxml2-utils at the pinned version. Otherwise it prints the reason and
# returns 1. The check runs on every use of a .deb, cached or fresh.
xmllint_verify() {
  local deb=$1 fields line pkg="" ver=""
  if ! fields="$(dpkg-deb -f "$deb" Package Version)"; then
    printf 'bootstrap: cannot read the control data of %s\n' "$deb" >&2
    return 1
  fi
  while IFS= read -r line; do
    case $line in
    "Package: "*) pkg=${line#"Package: "} ;;
    "Version: "*) ver=${line#"Version: "} ;;
    esac
  done <<< "$fields"
  if [[ $pkg != libxml2-utils ]]; then
    printf "bootstrap: %s is package '%s', want libxml2-utils\n" "$deb" "$pkg" >&2
    return 1
  fi
  if [[ $ver != "$LIBXML2_UTILS_VERSION" ]]; then
    printf "bootstrap: %s is version '%s', want the pinned '%s'\n" "$deb" "$ver" "$LIBXML2_UTILS_VERSION" >&2
    return 1
  fi
}

# ensure_xmllint: the system xmllint when one is on PATH, otherwise the pinned libxml2-utils package unpacked without root.
ensure_xmllint() {
  local sys_xmllint XML_DIR deb fresh candidate
  local -a debs=()
  if sys_xmllint="$(command -v xmllint 2> /dev/null)" && [[ -n $sys_xmllint && $sys_xmllint != "$BIN/xmllint" ]]; then
    link "$sys_xmllint" "$BIN/xmllint"
    log "xmllint: using system $sys_xmllint"
    return 0
  fi
  XML_DIR="$TOOLS/libxml2-utils-$LIBXML2_UTILS_VERSION"
  if [[ ! -x "$XML_DIR/usr/bin/xmllint" ]]; then
    need apt-get
    need dpkg-deb
    mkdir -p "$DL/apt"
    deb="$DL/apt/libxml2-utils_${LIBXML2_UTILS_VERSION/:/%3a}_amd64.deb"
    if [[ -f $deb ]]; then
      xmllint_verify "$deb" || die "the cached $deb is not the pinned package; remove it and run again"
    else
      # apt-get chooses the name of the file it saves, and the archive can list the package under a variant such as
      # amd64v3. So the name is never predicted: the download goes into an empty directory of its own, where exactly one
      # .deb must appear, and that file is verified before it takes the stable name.
      fresh="$(mktemp -d "$DL/apt/xmllint.XXXXXX")" || die "cannot create a download directory under $DL/apt"
      (cd "$fresh" && apt-get download "libxml2-utils=$LIBXML2_UTILS_VERSION") || {
        rm -rf -- "$fresh"
        die "apt-get download libxml2-utils failed"
      }
      for candidate in "$fresh"/*.deb; do
        if [[ -f $candidate ]]; then debs+=("$candidate"); fi
      done
      if ((${#debs[@]} != 1)); then
        rm -rf -- "$fresh"
        die "apt-get download libxml2-utils=$LIBXML2_UTILS_VERSION saved ${#debs[@]} .deb file(s), want exactly 1"
      fi
      xmllint_verify "${debs[0]}" || {
        rm -rf -- "$fresh"
        die "the download is not the pinned package"
      }
      mv -- "${debs[0]}" "$deb"
      rm -rf -- "$fresh"
    fi
    mkdir -p "$XML_DIR"
    dpkg-deb -x "$deb" "$XML_DIR"
  fi
  link "$XML_DIR/usr/bin/xmllint" "$BIN/xmllint"
}
