# Sourced by scripts/run.sh and scripts/check-wiring.sh; not run directly.
# The gate registry is scripts/gates.tsv: one entry per line, four TAB-separated fields (surface, entry-id, type,
# command). A line starting with '#' is a comment. A line '#allowed <surface> <type>[,<type>]' replaces the default
# allowed types of a local surface (see default_allowed).

REGISTRY_SURFACES="pre-commit commit-msg pre-push pull-request"
REGISTRY_TYPES="format message-lint leak-scan check test"

# default_allowed SURFACE: the types a local surface holds unless the registry overrides them (contract C6).
default_allowed() {
  case "$1" in
  pre-commit) echo "format" ;;
  commit-msg) echo "message-lint" ;;
  pre-push) echo "leak-scan" ;;
  *) echo "" ;;
  esac
}

# registry_split LINE: sets R_SURFACE, R_ID, R_TYPE and R_CMD from one row. Returns 1 unless the row has at least three
# tabs and four non-empty fields. The fields are cut by hand: bash read would merge an empty field into its neighbour,
# and a command may itself contain tabs, so it keeps everything after the third tab.
registry_split() {
  local line=$1 tab=$'\t' rest
  R_SURFACE=${line%%"${tab}"*}
  rest=${line#*"${tab}"}
  R_ID=${rest%%"${tab}"*}
  rest=${rest#*"${tab}"}
  R_TYPE=${rest%%"${tab}"*}
  R_CMD=${rest#*"${tab}"}
  [[ $line == *"${tab}"*"${tab}"*"${tab}"* ]] || return 1
  [[ -n $R_SURFACE && -n $R_ID && -n $R_TYPE && -n $R_CMD ]]
}
