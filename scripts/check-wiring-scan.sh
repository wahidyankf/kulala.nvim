#!/usr/bin/env bash
# Sourced by scripts/check-wiring.sh; not run directly. scan_file reads one hook or workflow file and records what the
# wiring rules need: gate calls (G), --entry calls (X), bypass tokens (B), and run: lines (R).
# A step is a YAML list item; a hook has no list items, so its body is one step.
# ---- records -----------------------------------------------------------------------------------
G_FILE=() G_LINE=() G_STEP=() G_NAME=()
X_FILE=() X_LINE=() X_STEP=() X_NAME=() X_ID=()
B_FILE=() B_LINE=() B_STEP=() B_WHY=()
R_FILE=() R_LINE=() R_TEXT=()

scan_file() { # scan_file REL ABS
  local rel=$1 abs=$2 line lineno=0 step=0 gname
  local re_gate='run\.sh[[:space:]]+gate[[:space:]]+([a-z][a-z-]*)'
  local re_entry='--entry[[:space:]]+([a-z0-9][a-z0-9-]*)'
  local re_item='^[[:space:]]*-[[:space:]]'
  local re_run='^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]*(.*)$'
  local re_cont='continue-on-error:[[:space:]]*true'
  local re_or='\|\|[[:space:]]*(true|:)'
  local re_seten='set[[:space:]]+\+e'
  while IFS= read -r line || [[ -n $line ]]; do
    lineno=$((lineno + 1))
    [[ $line =~ ^[[:space:]]*# ]] && continue
    [[ $line =~ $re_item ]] && step=$((step + 1))
    if [[ $line =~ $re_gate ]]; then
      gname=${BASH_REMATCH[1]}
      G_FILE+=("$rel") G_LINE+=("$lineno") G_STEP+=("$rel#$step") G_NAME+=("$gname")
      if [[ $line =~ $re_entry ]]; then
        X_FILE+=("$rel") X_LINE+=("$lineno") X_STEP+=("$rel#$step") X_NAME+=("$gname") X_ID+=("${BASH_REMATCH[1]}")
      fi
    fi
    if [[ $line =~ $re_cont ]]; then
      B_FILE+=("$rel") B_LINE+=("$lineno") B_STEP+=("$rel#$step") B_WHY+=("continue-on-error: true")
    fi
    if [[ $line =~ $re_or ]]; then
      B_FILE+=("$rel") B_LINE+=("$lineno") B_STEP+=("$rel#$step") B_WHY+=("'|| true' or '|| :'")
    fi
    if [[ $line =~ $re_seten ]]; then
      B_FILE+=("$rel") B_LINE+=("$lineno") B_STEP+=("$rel#$step") B_WHY+=("set +e")
    fi
    if [[ $line =~ $re_run ]]; then
      R_FILE+=("$rel") R_LINE+=("$lineno") R_TEXT+=("${BASH_REMATCH[2]}")
    fi
  done < "$abs"
}

