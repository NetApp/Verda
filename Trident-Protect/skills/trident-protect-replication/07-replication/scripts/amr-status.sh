#!/usr/bin/env bash
# amr-status.sh - show AppMirrorRelationships (SnapMirror replication) and whether they are healthy. Read-only.
#
# Usage:  ./amr-status.sh [-n NAMESPACE | -A] [--name NAME] [--conditions] [--updates]
#                         [--wait STATE [--timeout SECONDS]] [--context C]
#
# Run it on the DESTINATION cluster, where the AppMirrorRelationship lives. One line per
# relationship: desired state, state, whether the last transfer is within the recurrence
# rule (RecurrenceRuleCompliant), the last transfer and the next one, the error, and a
# verdict: OK, CHECK (with the reason) or the state the relationship is moving to.
# --conditions lists every condition (Established, Transferring, LastTransferSucceeded,
# RecurrenceRuleCompliant, Promoted, TargetNamespacesUpdated, ApplicationCRUpdated).
# --updates also lists the AppMirrorUpdates (one per transfer) and the TridentMirror-
# Relationships (one per volume) of the namespace. --wait STATE (needs --name and -n) polls
# until .status.state is STATE (for example Established or Promoted); exit 0 reached, 1
# failed, 2 timed out. Without -n the current namespace of the context is used; -A = all.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

NS="" ALL=0 NAME="" COND=0 UPD=0 WAIT="" TIMEOUT=900
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    -A|--all-namespaces) ALL=1; shift ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    --conditions) COND=1; shift ;;
    --updates) UPD=1; shift ;;
    --wait) need_value "$1" "${2-}"; WAIT=$2; shift 2 ;;
    --timeout) need_value "$1" "${2-}"; check_uint "--timeout" "$2"; TIMEOUT=$2; shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq
tp_preflight
AMR=$(qual appmirrorrelationship)

if [ -n "$WAIT" ]; then
  [ -n "$NAME" ] || die "--wait needs --name"
  NS=$(resolve_ns "$NS")
  wait_state appmirrorrelationship "$NAME" "$NS" "$TIMEOUT" "$WAIT" || exit $?
  exit 0
fi

if [ "$ALL" = 1 ]; then scope=(-A); else NS=$(resolve_ns "$NS"); scope=(-n "$NS"); fi
if [ -n "$NAME" ]; then
  [ "$ALL" = 0 ] || die "--name needs -n NAMESPACE, not -A"
  json=$(kc get "$AMR" "$NAME" "${scope[@]}" -o json | jq '{items: [.]}')
else
  json=$(kc get "$AMR" "${scope[@]}" -o json)
fi

if [ "$(printf '%s' "$json" | jq '.items | length')" = 0 ]; then
  echo "No AppMirrorRelationship found. They live on the destination cluster, in the namespace of the destination application." >&2
  exit 0
fi

# shellcheck disable=SC2016  # a jq program: $t and $d are jq variables, not shell ones
rows='
  def cond($t): ((.status.conditions // []) | map(select(.type==$t)) | first) // {};
  def health:
    (.spec.desiredState // "") as $d | (.status.state // "") as $s |
    if $d == "Established" then
      (if $s != "Established" then "waiting: " + (if $s == "" then "no state yet" else $s end)
       elif ((.status.error // "") | tostring) != "" then "CHECK: error reported (see ERROR)"
       elif (cond("LastTransferSucceeded").status // "") != "True" then "CHECK: last transfer did not succeed"
       elif (cond("RecurrenceRuleCompliant").status // "") == "False" then "CHECK: " + (cond("RecurrenceRuleCompliant").reason // "not compliant")
       else "OK" end)
    elif $d == "Promoted" then (if $s == "Promoted" then "promoted (no more transfers)" else "promoting: " + $s end)
    else "?" end;
  .items[] | [ .metadata.namespace, .metadata.name, (.spec.desiredState // "-"), (.status.state // "-"),
    (cond("RecurrenceRuleCompliant").status // "-"), (cond("LastTransferSucceeded").message // "-"),
    (cond("Transferring").message // "-"),
    (((.status.error // "") | tostring) | if . == "" then "-" else .[0:90] end), health ] | @tsv'
{
  printf 'NAMESPACE\tNAME\tDESIRED\tSTATE\tCOMPLIANT\tLAST TRANSFER\tTRANSFERRING\tERROR\tVERDICT\n'
  printf '%s' "$json" | jq -r "$rows"
} | tp_table

if [ "$COND" = 1 ]; then
  printf '%s' "$json" | jq -r '.items[] | "\n== \(.metadata.namespace)/\(.metadata.name)", (.status.conditions // [] | .[] | [.type, .status, .reason, .lastTransitionTime, .message] | @tsv)' | tp_table
fi
if [ "$UPD" = 1 ]; then
  nsl=$(printf '%s' "$json" | jq -r '[.items[].metadata.namespace] | unique | .[]')
  for n in $nsl; do
    echo; echo "== AppMirrorUpdates in $n"
    kc get "$(qual appmirrorupdate)" -n "$n" 2>&1 || true
    echo; echo "== TridentMirrorRelationships in $n"
    kc get tridentmirrorrelationships.trident.netapp.io -n "$n" 2>&1 || true
  done
fi
