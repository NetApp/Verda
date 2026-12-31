#!/usr/bin/env bash
# Shared helpers for the Trident Protect examples. Source this file:
#   source "$here/../../lib/tp-common.sh"
# Requires: kubectl, jq, base64. tridentctl-protect is optional.
# Written for bash 3.2 (macOS) and newer: no mapfile, no ${var,,}, no associative arrays.

# Namespace where Trident Protect and its AppVaults live.
# shellcheck disable=SC2034  # the variables below are used by the scripts that source this file
TP_SYSTEM_NS="${TP_SYSTEM_NAMESPACE:-trident-protect}"
TP_GROUP="protect.trident.netapp.io"
TP_API_VERSION="$TP_GROUP/v1"

die()  { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARN: $*" >&2; }
info() { echo "$*" >&2; }

# Print the header comment of a script (lines 2 up to the first 'set -euo' line) as help text.
show_help() { sed -n '2,/^set -euo/p' "$1" | sed '$d' | sed 's/^# \{0,1\}//'; }

require_cmd() {
  local c
  for c in "$@"; do command -v "$c" >/dev/null 2>&1 || die "$c is not installed or not in PATH"; done
}

# Abort if an option has no value: need_value "$1" "${2-}"
need_value() { [ -n "${2-}" ] || die "$1 needs a value"; }

# kubectl with the optional --context (TP_CONTEXT, set by --context or the environment).
kc() {
  if [ -n "${TP_CONTEXT:-}" ]; then kubectl --context "$TP_CONTEXT" "$@"; else kubectl "$@"; fi
}

# qual <kind[,kind...]>: fully qualified resource names. The short names (applications,
# backups, schedules, snapshots) also exist in Argo CD, Velero, Astra and others, so a short
# name can hit the wrong CRD.
qual() {
  local out="" k
  local IFS=,
  for k in $1; do out="$out${out:+,}$k.$TP_GROUP"; done
  printf '%s' "$out"
}

# Quote a string as a JSON string, which is also a valid YAML double-quoted scalar.
# printf is a shell builtin, so secret values never show up in a process list.
json_q() { printf '%s' "$1" | jq -Rs .; }

# check_name <label> <value>: DNS-1123 label (lowercase letters, digits, hyphens; at most 63 characters).
check_name() {
  case "$2" in
    ""|-*|*-|*[!a-z0-9-]*) die "$1 '$2' is not a valid Kubernetes name (lowercase letters, digits and hyphens, not starting or ending with a hyphen)" ;;
  esac
  [ "${#2}" -le 63 ] || die "$1 '$2' is longer than 63 characters"
}

# check_uint <label> <value> [max]
check_uint() {
  case "$2" in ""|*[!0-9]*) die "$1 must be a non-negative integer, got '$2'" ;; esac
  if [ -n "${3-}" ] && [ "$2" -gt "$3" ]; then die "$1 must be at most $3, got '$2'"; fi
  return 0
}

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# default_name <prefix> <app>: prefix-app-YYYYmmdd-HHMMSS, at most 63 characters.
# The app part is shortened to fit; the 17 characters are the two hyphens and the timestamp.
default_name() {
  local base max
  max=$((63 - ${#1} - 17))
  [ "$max" -ge 1 ] || die "name prefix '$1' is too long (at most 45 characters)"
  base="${2:0:$max}"
  while [ "${base%-}" != "$base" ]; do base="${base%-}"; done
  [ -n "$base" ] || die "cannot build a name from application '$2'"
  printf '%s-%s-%s' "$1" "$base" "$(date -u +%Y%m%d-%H%M%S)"
}

# Namespace for a command: the given one, else the current context's, else "default".
resolve_ns() {
  local ns=${1-}
  [ -n "$ns" ] || ns=$(kc config view --minify -o jsonpath='{..namespace}' 2>/dev/null || true)
  printf '%s' "${ns:-default}"
}

# Abort unless the user's confirmed run (--yes) or it is a dry run.
require_yes() {
  [ "${ASSUME_YES:-0}" = 1 ] || [ "${DRY_RUN:-0}" = 1 ] || die "$1 Ask the user, then re-run with --yes."
}

# tp_preflight: the Trident Protect CRDs must exist on the cluster (skipped in a dry run).
tp_preflight() {
  [ "${DRY_RUN:-0}" = 1 ] && return 0
  kc get crd applications.protect.trident.netapp.io >/dev/null 2>&1 \
    || die "Trident Protect CRDs not found. Wrong kubectl context? Run 00-prerequisites/scripts/check-env.sh"
  return 0
}

# tp_require_exists <kind> <name> <namespace>: fail if missing (only warn in a dry run).
tp_require_exists() {
  local out rc=0
  out=$(kc get "$(qual "$1")" "$2" -n "$3" -o name 2>&1) || rc=$?
  if [ "$rc" -ne 0 ]; then
    if [ "${DRY_RUN:-0}" = 1 ]; then warn "could not verify $1/$2 in namespace $3: $out"; return 0; fi
    die "$1 '$2' not found in namespace '$3' ($out)"
  fi
  return 0
}

# submit_yaml <create|apply> <yaml>: print it (dry run) or send it to the cluster.
# 'create' fails if the object exists, so nothing is overwritten by accident.
submit_yaml() {
  if [ "${DRY_RUN:-0}" = 1 ]; then printf '%s\n' "$2"; return 0; fi
  printf '%s\n' "$2" | kc "$1" -f -
}

# wait_state <kind> <name> <namespace> [timeout seconds] [success regex]
# Polls .status.state. Returns 0 on success, 1 on Failed/Error, 2 on timeout.
wait_state() {
  local kind name=$2 ns=$3 timeout=${4:-600} ok=${5:-Completed} st deadline
  kind=$(qual "$1")
  deadline=$((SECONDS + timeout))
  while :; do
    st=$(kc get "$kind" "$name" -n "$ns" -o jsonpath='{.status.state}' 2>/dev/null || true)
    if [ -n "$st" ] && printf '%s' "$st" | grep -Eqx "$ok"; then info "$kind/$name: $st"; return 0; fi
    case "$st" in
      Failed|Error)
        info "$kind/$name: $st"
        kc get "$kind" "$name" -n "$ns" -o jsonpath='{.status}' >&2 2>/dev/null || true
        echo >&2
        return 1 ;;
    esac
    if [ "$SECONDS" -ge "$deadline" ]; then info "$kind/$name: still '${st:-unknown}' after ${timeout}s"; return 2; fi
    sleep "${TP_POLL_INTERVAL:-10}"
  done
}

# matchlabels_yaml <indent> <k=v,k=v>: a matchLabels block.
matchlabels_yaml() {
  local ind=$1 pair key val
  local -a pairs
  # read -a splits without pathname expansion, so '*' or '?' in a label stay as typed.
  IFS=, read -r -a pairs <<EOT
$2
EOT
  [ "${#pairs[@]}" -gt 0 ] || die "matchLabels needs at least one key=value"
  printf '%smatchLabels:\n' "$ind"
  for pair in "${pairs[@]}"; do
    case "$pair" in *=*) ;; *) die "label '$pair' must look like key=value" ;; esac
    key=${pair%%=*}; val=${pair#*=}
    printf '%s  %s: %s\n' "$ind" "$(json_q "$key")" "$(json_q "$val")"
  done
}

# annotations_block <indent> [key=value ...]: prints nothing without arguments.
annotations_block() {
  local ind=$1 kv; shift
  [ $# -gt 0 ] || return 0
  printf '%sannotations:\n' "$ind"
  for kv in "$@"; do
    case "$kv" in *=*) ;; *) die "annotation '$kv' must look like key=value" ;; esac
    printf '%s  %s: %s\n' "$ind" "$(json_q "${kv%%=*}")" "$(json_q "${kv#*=}")"
  done
}

# resource_filter_yaml <indent> <include|exclude> <match spec>...
# A match spec is key=value fields separated by ';' (keys: kind, group, version, names,
# namespaces, labels). Lists use '|' as separator. Examples:
#   'kind=PersistentVolumeClaim'
#   'kind=Deployment;group=apps;version=v1;names=db|web;labels=app=shop'
# Matchers are ORed; the fields inside one matcher are ANDed (Trident Protect semantics).
resource_filter_yaml() {
  local ind=$1 mode=$2 crit spec field key val out first
  shift 2
  case "$mode" in include) crit=Include ;; exclude) crit=Exclude ;; *) die "filter mode must be include or exclude" ;; esac
  [ $# -gt 0 ] || die "a resource filter needs at least one --match"
  printf '%sresourceFilter:\n%s  resourceSelectionCriteria: %s\n%s  resourceMatchers:\n' "$ind" "$ind" "$crit" "$ind"
  for spec in "$@"; do
    first=1
    while IFS= read -r field; do
      [ -n "$field" ] || continue
      key=${field%%=*}; val=${field#*=}
      [ "$key" != "$field" ] || die "bad --match field '$field' (use key=value)"
      case "$key" in
        names|namespaces|labels)
          case "$val" in ""|"|"*|*"|"|*"||"*) die "--match '$key' needs a non-empty list separated by '|', got '$val'" ;; esac ;;
      esac
      case "$key" in
        kind|group|version) out="$key: $(json_q "$val")" ;;
        names|namespaces)   out="$key: $(printf '%s' "$val" | jq -Rc 'split("|")')" ;;
        labels)             out="labelSelectors: $(printf '%s' "$val" | jq -Rc 'split("|")')" ;;
        *) die "unknown --match key '$key' (kind, group, version, names, namespaces, labels)" ;;
      esac
      if [ "$first" = 1 ]; then printf '%s    - %s\n' "$ind" "$out"; first=0
      else printf '%s      %s\n' "$ind" "$out"; fi
    done <<EOF
$(printf '%s' "$spec" | tr ';' '\n')
EOF
    [ "$first" = 0 ] || die "empty --match"
  done
}

# tp_table: align tab-separated input in columns (column if installed, else as is).
tp_table() { if command -v column >/dev/null 2>&1; then column -t -s "$(printf '\t')"; else cat; fi; }

# indent_file <indent> <file>
indent_file() { sed "s/^/$1/" "$2"; }

# kc_ctx <context> <kubectl args...>: kubectl against another cluster (replication works on two).
kc_ctx() { local c=$1; shift; kubectl --context "$c" "$@"; }

# pairs_yaml <indent> <key> <a:b,a:b,...>: a list of {source, destination} pairs
# (namespaceMapping, storageClassMapping). A '*' source is a wildcard in storageClassMapping.
pairs_yaml() {
  local ind=$1 key=$2 pair
  local -a pairs
  # read -a splits without pathname expansion, so a '*' source stays a '*'.
  IFS=, read -r -a pairs <<EOT
$3
EOT
  [ "${#pairs[@]}" -gt 0 ] || die "$key needs at least one source:destination pair"
  printf '%s%s:\n' "$ind" "$key"
  for pair in "${pairs[@]}"; do
    case "$pair" in ?*:?*) ;; *) die "mapping '$pair' must look like source:destination" ;; esac
    printf '%s  - source: %s\n%s    destination: %s\n' "$ind" "$(json_q "${pair%%:*}")" "$ind" "$(json_q "${pair#*:}")"
  done
}

# submit_or_preview <create|apply> <yaml>: the safe default for scripts that change a cluster.
# --dry-run prints the YAML and never contacts the cluster. Without --yes (ASSUME_YES=1) the
# YAML is validated with a server dry run and nothing is created. With --yes it is sent.
submit_or_preview() {
  local verb=$1 yaml=$2
  if [ "${DRY_RUN:-0}" = 1 ]; then printf '%s\n' "$yaml"; return 0; fi
  if [ "${ASSUME_YES:-0}" != 1 ]; then
    echo "--- preview (nothing sent yet) ---"
    printf '%s\n' "$yaml"
    echo "--- end of preview ---"
    echo "--- server dry run ---"
    printf '%s\n' "$yaml" | kc "$verb" --dry-run=server -f - || echo "(the server rejected it, see above)"
    echo "Preview only. Check the output, ask the user, then re-run with --yes." >&2
    return 0
  fi
  printf '%s\n' "$yaml" | kc "$verb" -f -
}
