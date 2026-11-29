#!/usr/bin/env bash
# The plugin settings of scripts/bootstrap.sh: the state file the plugin reads at .tests/state/nvim/kulala/settings.json.
# bootstrap.sh sources this file, and scripts/bootstrap-settings.test.sh sources it and calls the functions alone. The
# caller provides log and die, and sets ROOT and SETTINGS.

# setting_get KEY: prints the value of KEY in the settings file, or nothing when the file or the key is missing.
setting_get() {
  node -e 'try { const v = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))[process.argv[2]]; process.stdout.write(v === undefined ? "" : String(v)) } catch (e) {}' "$SETTINGS" "$1"
}

# setting_set KEY VALUE: writes KEY to the settings file, keeping the other keys, and creates the file and its directory.
setting_set() {
  mkdir -p "$(dirname "$SETTINGS")"
  node -e 'const fs = require("fs"); const f = process.argv[1]; let s = {}; try { s = JSON.parse(fs.readFileSync(f, "utf8")) } catch (e) {} s[process.argv[2]] = process.argv[3]; fs.writeFileSync(f, JSON.stringify(s))' "$SETTINGS" "$1" "$2"
}

# ensure_parser_version_record: records the kulala_http parser version that lua/tree-sitter/tree-sitter.json declares, as
# parser_ver. The plugin reinstalls the parser when this record differs from that version, and the reinstall goes through
# nvim-treesitter main, which the pinned Neovim cannot run. So a missing or stale record must be fixed here. The file is
# written only when the record differs.
ensure_parser_version_record() {
  local tree_json="$ROOT/lua/tree-sitter/tree-sitter.json" want
  want="$(node -e 'try { const v = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).metadata.version; if (typeof v !== "string" || v === "") process.exit(1); process.stdout.write(v) } catch (e) { process.exit(1) }' "$tree_json")" ||
    die "cannot read metadata.version from ${tree_json#"$ROOT/"}"
  if [[ "$(setting_get parser_ver)" == "$want" ]]; then
    log "present: kulala_http parser version $want in the settings record"
    return 0
  fi
  setting_set parser_ver "$want"
  log "recorded parser_ver $want in ${SETTINGS#"$ROOT/"}"
}
