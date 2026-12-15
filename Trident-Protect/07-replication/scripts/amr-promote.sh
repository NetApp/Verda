#!/usr/bin/env bash
# amr-promote.sh - fail over: promote the destination of an AppMirrorRelationship (desiredState Promoted).
#
# Usage:  ./amr-promote.sh --name NAME -n NAMESPACE [--snapshot BASENAME [--allow-older]]
#                          [--wait SECONDS] [--context C] [--yes] [--dry-run]
#
# Run it on the DESTINATION cluster. The relationship stops transferring, the destination
# volumes become read-write and the application's resources are created in the destination
# namespace(s). The source application is NOT stopped if it is still running, and the
# destination keeps the data of the last transfer only (asynchronous replication).
#
# By default the most recently transferred snapshot is used. --snapshot BASENAME sets
# spec.promotedSnapshot: the basename of the ShutdownSnapshot's archive path for a planned
# switch (see amr-shutdown-snapshot.sh), or of an older snapshot when --allow-older is also
# given (annotation protect.trident.netapp.io/allow-promotion-with-older-snapshots; SnapMirror
# then deletes the newer destination snapshots; find the basename with
# tridentctl-protect get appvaultcontent SOURCE_VAULT --app APP --show-resources snapshot --show-paths:
# it is the last component of PATH). Without
# --yes nothing is changed: it prints the current state and the patch. --wait polls for state
# Promoted. UNTESTED on a live cluster.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

NAME="" NS="" SNAP="" OLDER=0 WAIT=0 ASSUME_YES=0 DRY_RUN=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    --snapshot) need_value "$1" "${2-}"; SNAP=$2; shift 2 ;;
    --allow-older) OLDER=1; shift ;;
    --wait) need_value "$1" "${2-}"; check_uint "--wait" "$2"; WAIT=$2; shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq tridentctl-protect
[ -n "$NAME" ] && [ -n "$NS" ] || die "--name and -n NAMESPACE are required"
[ -z "$SNAP" ] || case "$SNAP" in */*) die "--snapshot takes the basename (the part after the last '/'), not a path" ;; esac
[ "$OLDER" = 0 ] || [ -n "$SNAP" ] || die "--allow-older needs --snapshot"

pargs=(patch amr "$NAME" -n "$NS" --desired-state promoted)
[ -z "$SNAP" ] || pargs+=(--promoted-snapshot "$SNAP")
[ -z "${TP_CONTEXT:-}" ] || pargs+=(--context "$TP_CONTEXT")
patch="tridentctl-protect ${pargs[*]}"
if [ "$DRY_RUN" = 1 ]; then
  echo "Would run: $patch"
  [ "$OLDER" = 0 ] || echo "Would annotate it: protect.trident.netapp.io/allow-promotion-with-older-snapshots=true"
  exit 0
fi
tp_preflight
AMR=$(qual appmirrorrelationship)
cur=$(kc get "$AMR" "$NAME" -n "$NS" -o json) || die "AppMirrorRelationship $NAME not found in namespace $NS (it lives on the destination cluster)"
desired=$(printf '%s' "$cur" | jq -r '.spec.desiredState // ""')
state=$(printf '%s' "$cur" | jq -r '.status.state // ""')
lt=$(printf '%s' "$cur" | jq -r '(.status.conditions // []) | map(select(.type=="LastTransferSucceeded")) | first | .message // "unknown"')
info "Context: ${TP_CONTEXT:-$(kc config current-context 2>/dev/null || echo '?')}   relationship $NS/$NAME: desired $desired, state ${state:-unknown}"
info "Last transfer: $lt"
[ "$desired" != "Promoted" ] || { info "Already promoted (desiredState Promoted). Nothing to do."; exit 0; }
[ "$state" = "Established" ] || warn "the relationship is not in state Established (it is '${state:-unknown}'): the destination may not hold a complete, recent copy"
warn "The source application is not stopped by a failover. If the source cluster is still up, stop the application there to avoid two writers."
echo "Command: $patch"
if [ "$OLDER" = 1 ]; then
  warn "DATA LOSS: SnapMirror deletes the destination snapshots that are newer than the one you promote."
  echo "Annotation: protect.trident.netapp.io/allow-promotion-with-older-snapshots=true"
fi
if [ "$ASSUME_YES" != 1 ]; then
  info "--- preview (CLI --dry-run) ---"
  tridentctl-protect "${pargs[@]}" --dry-run --output yaml || true
  info "--- end of preview ---"
  echo "Preview only. Check the output, ask the user, then re-run with --yes." >&2
  exit 0
fi
if [ "$OLDER" = 1 ]; then
  kc annotate "$AMR" "$NAME" -n "$NS" --overwrite protect.trident.netapp.io/allow-promotion-with-older-snapshots=true
fi
tridentctl-protect "${pargs[@]}"
if [ "$WAIT" -gt 0 ]; then
  rc=0
  wait_state appmirrorrelationship "$NAME" "$NS" "$WAIT" Promoted || rc=$?
  kc get "$AMR" "$NAME" -n "$NS" -o json | jq -r '(.status.conditions // [])[] | select(.type=="Promoted" or .type=="TargetNamespacesUpdated" or .type=="ApplicationCRUpdated") | "\(.type)\t\(.status)\t\(.reason)\t\(.message)"' | tp_table
  exit "$rc"
fi
info "Patched. Follow it with: ./amr-status.sh -n $NS --name $NAME --wait Promoted${TP_CONTEXT:+ --context $TP_CONTEXT}"
