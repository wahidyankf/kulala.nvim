#!/usr/bin/env bash
# Runner-native wiring check (contract C1, C2, C6, C8 and rules W01 to W10 of the test and gate contract) for a
# repository whose gate registry is scripts/gates.tsv. Prints 'path:line RULE message' for each finding.
# Exit: 0 clean, 1 findings, 2 usage error. WIRING_ROOT overrides the repository root (the test script uses it).
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=registry-lib.sh
. "$here/registry-lib.sh"
ROOT="${WIRING_ROOT:-$(cd "$here/.." && pwd)}"
REG_REL="scripts/gates.tsv"
REG="$ROOT/$REG_REL"
PINS="$ROOT/scripts/tool-pins.conf"
LOCAL_SURFACES="pre-commit commit-msg pre-push"
findings=0

[[ $# -eq 0 ]] || {
  echo "usage: check-wiring.sh" >&2
  exit 2
}
[[ -f $REG ]] || {
  echo "check-wiring: no registry at $REG_REL" >&2
  exit 2
}

# report PATH LINE RULE MESSAGE
report() {
  printf '%s:%s %s %s\n' "$1" "$2" "$3" "$4"
  findings=$((findings + 1))
}

# ---- the registry ----------------------------------------------------------------------------------------------
E_LINE=() E_SURFACE=() E_ID=() E_TYPE=() E_CMD=()
declare -A ALLOWED=() DECLARED=() SEEN_ID=() ID_SURFACE=()
lineno=0
while IFS= read -r line || [[ -n $line ]]; do
  lineno=$((lineno + 1))
  if [[ $line == '#allowed'* ]]; then
    read -r _ allowed_surface allowed_types <<< "$line"
    if [[ -z ${allowed_surface:-} || -z ${allowed_types:-} ]]; then
      report "$REG_REL" "$lineno" REG "an allowed line needs '#allowed <surface> <type>[,<type>]'"
    else
      ALLOWED[$allowed_surface]="${allowed_types//,/ }"
    fi
    continue
  fi
  [[ -z $line || $line == '#'* ]] && continue
  if ! registry_split "$line"; then
    report "$REG_REL" "$lineno" REG "an entry needs four non-empty TAB-separated fields: surface, id, type, command"
    continue
  fi
  if [[ " $REGISTRY_SURFACES " != *" $R_SURFACE "* ]]; then
    report "$REG_REL" "$lineno" REG "surface '$R_SURFACE' is not one of: $REGISTRY_SURFACES"
    continue
  fi
  if [[ " $REGISTRY_TYPES " != *" $R_TYPE "* ]]; then
    report "$REG_REL" "$lineno" REG "type '$R_TYPE' of entry $R_ID is not one of: $REGISTRY_TYPES"
    continue
  fi
  if [[ -n ${SEEN_ID[$R_ID]:-} ]]; then
    report "$REG_REL" "$lineno" REG "entry id $R_ID is declared twice"
    continue
  fi
  SEEN_ID[$R_ID]=$lineno
  ID_SURFACE[$R_ID]=$R_SURFACE
  DECLARED[$R_SURFACE]=1
  E_LINE+=("$lineno") E_SURFACE+=("$R_SURFACE") E_ID+=("$R_ID") E_TYPE+=("$R_TYPE") E_CMD+=("$R_CMD")
done < "$REG"

# ---- W07: a local surface holds only the types it allows ----------------------------------------------------
for i in "${!E_SURFACE[@]}"; do
  s=${E_SURFACE[$i]}
  case " $LOCAL_SURFACES " in
  *" $s "*) ;;
  *) continue ;;
  esac
  allowed_list="${ALLOWED[$s]:-$(default_allowed "$s")}"
  case " $allowed_list " in
  *" ${E_TYPE[$i]} "*) ;;
  *) report "$REG_REL" "${E_LINE[$i]}" W07 "entry ${E_ID[$i]} is type ${E_TYPE[$i]}, outside the allowed list of local surface $s ($allowed_list)" ;;
  esac
done

# ---- hook and workflow files: see check-wiring-scan.sh
# shellcheck source=check-wiring-scan.sh
. "$here/check-wiring-scan.sh"

shopt -s nullglob
for hook in "$ROOT"/.githooks/*; do
  [[ -f $hook ]] && scan_file ".githooks/${hook##*/}" "$hook"
done
workflows=("$ROOT"/.github/workflows/*.yml "$ROOT"/.github/workflows/*.yaml)
for wf in "${workflows[@]}"; do
  scan_file ".github/workflows/${wf##*/}" "$wf"
done

# ---- W09: every workflow holds an active top-level trigger; a commented-out on: block never runs --------------
# YAML reads the bare key and the quoted keys "on" and 'on' alike, so all three count. The key is active when it has
# an inline value, or when the next line that is neither blank nor a comment is indented under it.
re_trigger='^(on|"on"|'\''on'\''):(.*)$'
has_trigger() { # has_trigger FILE: 0 when the file holds an active top-level on: key
  local file=$1 line rest value seen=0
  while IFS= read -r line || [[ -n $line ]]; do
    if ((seen == 0)); then
      [[ $line =~ $re_trigger ]] || continue
      rest=${BASH_REMATCH[2]}
      value=${rest#"${rest%%[![:space:]]*}"}
      if [[ -n $value && $value != '#'* ]]; then return 0; fi
      seen=1
      continue
    fi
    [[ $line =~ ^[[:space:]]*$ || $line =~ ^[[:space:]]*# ]] && continue
    [[ $line =~ ^[[:space:]] ]] && return 0
    return 1
  done < "$file"
  return 1
}
for wf in "${workflows[@]}"; do
  if ! has_trigger "$wf"; then
    report ".github/workflows/${wf##*/}" 1 W09 \
      "workflow has no active on: trigger; GitHub reports a failed run with no jobs on every push"
  fi
done

# ---- W10: every workflow file is exactly one YAML document; GitHub rejects a multi-document workflow----------------
# A document start marker is "---" at column 0 followed by the end of the line or whitespace. A document end marker
# is a line that begins with "...". A second start marker, or content after an end marker, is a finding.
re_start='^---([[:space:]]|$)'
for wf in "${workflows[@]}"; do
  wf_rel=".github/workflows/${wf##*/}"
  lineno=0 starts=0 end_line=0 end_reported=0
  while IFS= read -r line || [[ -n $line ]]; do
    lineno=$((lineno + 1))
    if [[ $line =~ $re_start ]]; then
      starts=$((starts + 1))
      if ((starts == 2)); then
        report "$wf_rel" "$lineno" W10 "a second document start marker at line $lineno; GitHub rejects a multi-document workflow"
      fi
      continue
    fi
    if [[ $line == ...* ]]; then
      ((end_line == 0)) && end_line=$lineno
      continue
    fi
    if ((end_line > 0 && end_reported == 0)) && [[ -n ${line//[[:space:]]/} && ! $line =~ ^[[:space:]]*# ]]; then
      end_reported=1
      report "$wf_rel" "$lineno" W10 "content after the document end marker at line $end_line; GitHub rejects a multi-document workflow"
    fi
  done < "$wf"
done
# ---- W02: a hook or workflow names a surface, or an entry, the registry does not declare -----------------------
for i in "${!G_NAME[@]}"; do
  if [[ -z ${DECLARED[${G_NAME[$i]}]:-} ]]; then
    report "${G_FILE[$i]}" "${G_LINE[$i]}" W02 "calls gate ${G_NAME[$i]}, a surface the registry does not declare"
  fi
done
for i in "${!X_ID[@]}"; do
  declared_on="${ID_SURFACE[${X_ID[$i]}]:-}"
  if [[ -z $declared_on ]]; then
    report "${X_FILE[$i]}" "${X_LINE[$i]}" W02 "passes --entry ${X_ID[$i]}, an entry the registry does not declare"
  elif [[ $declared_on != "${X_NAME[$i]}" ]]; then
    report "${X_FILE[$i]}" "${X_LINE[$i]}" W02 "passes --entry ${X_ID[$i]} to gate ${X_NAME[$i]}; the entry is declared on $declared_on"
  fi
done

# ---- W01 and W04: each local surface with entries has a hook that calls it -----------------------------------
for s in ${LOCAL_SURFACES}; do
  count=0 first=""
  for i in "${!E_SURFACE[@]}"; do
    if [[ ${E_SURFACE[$i]} == "$s" ]]; then
      count=$((count + 1))
      [[ -n $first ]] || first=${E_LINE[$i]}
    fi
  done
  ((count > 0)) || continue
  if [[ -f $ROOT/.githooks/$s ]]; then
    where=".githooks/$s"
  else
    report "$REG_REL" "$first" W04 "local surface $s has $count entries and no hook file .githooks/$s"
    where="$REG_REL"
  fi
  called=0
  for i in "${!G_NAME[@]}"; do
    if [[ ${G_FILE[$i]} == ".githooks/$s" && ${G_NAME[$i]} == "$s" ]]; then called=1; fi
  done
  if ((called == 0)); then
    report "$where" "${first}" W01 "no hook calls 'run.sh gate $s'"
  fi
done
for i in "${!G_NAME[@]}"; do
  case "${G_FILE[$i]}" in
  .githooks/*)
    if [[ ".githooks/${G_NAME[$i]}" != "${G_FILE[$i]}" ]]; then
      report "${G_FILE[$i]}" "${G_LINE[$i]}" W01 "a hook runs only its own surface, but it calls gate ${G_NAME[$i]}"
    fi
    ;;
  esac
done

# ---- W01, W03: the pull-request surface is called by one workflow step per entry -----------------------------
pr_first="" pr_count=0 pr_calls=0
for i in "${!E_SURFACE[@]}"; do
  if [[ ${E_SURFACE[$i]} == pull-request ]]; then
    pr_count=$((pr_count + 1))
    [[ -n $pr_first ]] || pr_first=${E_LINE[$i]}
  fi
done
for i in "${!G_NAME[@]}"; do
  if [[ ${G_NAME[$i]} == pull-request ]]; then pr_calls=$((pr_calls + 1)); fi
done
if ((pr_count > 0 && pr_calls == 0)); then
  report "$REG_REL" "$pr_first" W03 "pull-request has $pr_count entries and no workflow step calls 'run.sh gate pull-request'"
fi
for i in "${!E_SURFACE[@]}"; do
  [[ ${E_SURFACE[$i]} == pull-request ]] || continue
  id=${E_ID[$i]} cmd=${E_CMD[$i]} line=${E_LINE[$i]}
  declare -A steps=()
  for j in "${!X_ID[@]}"; do
    if [[ ${X_NAME[$j]} == pull-request && ${X_ID[$j]} == "$id" ]]; then steps[${X_STEP[$j]}]=1; fi
  done
  case ${#steps[@]} in
  0) report "$REG_REL" "$line" W01 "pull-request entry $id is not called by a workflow step through --entry $id" ;;
  1) ;;
  *) report "$REG_REL" "$line" W01 "pull-request entry $id is called by ${#steps[@]} workflow steps; exactly one may call it" ;;
  esac
  for k in "${!R_TEXT[@]}"; do
    if [[ ${R_TEXT[$k]} == *"$cmd"* ]]; then
      report "${R_FILE[$k]}" "${R_LINE[$k]}" W01 "pull-request entry $id runs its command as a raw run: line; call it through --entry $id"
    fi
  done
  unset steps
done

# ---- W05: a step that calls gate, or a hook that does, can never fail --------------------------------------
declare -A gate_step=()
for i in "${!G_STEP[@]}"; do gate_step[${G_STEP[$i]}]=1; done
for i in "${!B_STEP[@]}"; do
  if [[ -n ${gate_step[${B_STEP[$i]}]:-} ]]; then
    report "${B_FILE[$i]}" "${B_LINE[$i]}" W05 "a step that calls gate can never fail: ${B_WHY[$i]}"
  fi
done

# ---- W06: a pinned tool version differs from the version a workflow installs by name -----------------------------
# A pin's rock revision (2.3.0-1) and a leading v are not part of the version a workflow names.
normalise_version() {
  local v=${1#v}
  printf '%s' "${v%-[0-9]*}"
}
if [[ -f $PINS ]]; then
  declare -A pin_version=()
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ ^([A-Z][A-Z0-9_]*)_VERSION=(.+)$ ]]; then
      pin_version[${BASH_REMATCH[1],,}]=${BASH_REMATCH[2]}
    fi
  done < "$PINS"
  for wf in "${workflows[@]}"; do
    [[ -f $wf ]] || continue
    wf_rel=".github/workflows/${wf##*/}"
    lineno=0
    while IFS= read -r line || [[ -n $line ]]; do
      lineno=$((lineno + 1))
      [[ $line =~ ^[[:space:]]*# ]] && continue
      for tool in "${!pin_version[@]}"; do
        re="(^|[^A-Za-z0-9_-])${tool}(==|@|[[:space:]]+)v?([0-9][0-9A-Za-z._+-]*)"
        if [[ $line =~ $re ]]; then
          installed=${BASH_REMATCH[3]} pinned=${pin_version[$tool]}
          if [[ "$(normalise_version "$installed")" != "$(normalise_version "$pinned")" ]]; then
            report "$wf_rel" "$lineno" W06 "workflow installs $tool $installed; scripts/tool-pins.conf pins $tool $pinned"
          fi
        fi
      done
    done < "$wf"
  done
fi

# ---- W08: the end-to-end workflow exists and runs the test:e2e target ----------------------------------------------
E2E_WF=".github/workflows/e2e.yml"
if [[ ! -f $ROOT/$E2E_WF ]]; then
  report "$E2E_WF" 1 W08 "no end-to-end workflow; it must run 'bash scripts/run.sh test:e2e' on a schedule or on main"
elif ! grep -Eq '^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]*bash[[:space:]]+scripts/run\.sh[[:space:]]+test:e2e([[:space:]]|$)' "$ROOT/$E2E_WF"; then
  report "$E2E_WF" 1 W08 "the end-to-end workflow does not run 'bash scripts/run.sh test:e2e'"
fi

if ((findings == 0)); then
  echo "check-wiring: clean: ${#E_ID[@]} registry entries, ${#G_NAME[@]} gate calls"
  exit 0
fi
echo "check-wiring: $findings finding(s)" >&2
exit 1
