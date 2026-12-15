#!/usr/bin/env bash
# amr-delete.sh - delete an AppMirrorRelationship (ends the replication).
#
# Usage:  ./amr-delete.sh --name NAME -n NAMESPACE [--even-if-not-promoted] [--context C] [--yes] [--dry-run]
#
# Run it on the DESTINATION cluster. Per the NetApp docs deleting the relationship of a
# PROMOTED destination leaves two independent applications; it is also the first step of a
# reverse resync. Deleting the relationship of an application that is still only a mirror
# (not promoted) is refused unless --even-if-not-promoted: the destination volumes are then
# still read-only SnapMirror copies and what is left is not documented. The Application,
# volumes and snapshots on both sides are not deleted by this script. Without --yes it
# only runs a server dry run. UNTESTED on a live cluster.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

NAME="" NS="" ANY=0 ASSUME_YES=0 DRY_RUN=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    --even-if-not-promoted) ANY=1; shift ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq
[ -n "$NAME" ] && [ -n "$NS" ] || die "--name and -n NAMESPACE are required"
AMR=$(qual appmirrorrelationship)
if [ "$DRY_RUN" = 1 ]; then echo "Would delete $AMR/$NAME in namespace $NS"; exit 0; fi
tp_preflight
cur=$(kc get "$AMR" "$NAME" -n "$NS" -o json) || die "AppMirrorRelationship $NAME not found in namespace $NS (it lives on the destination cluster)"
desired=$(printf '%s' "$cur" | jq -r '.spec.desiredState // ""')
state=$(printf '%s' "$cur" | jq -r '.status.state // ""')
info "Context: ${TP_CONTEXT:-$(kc config current-context 2>/dev/null || echo '?')}   relationship $NS/$NAME: desired $desired, state ${state:-unknown}"
if [ "$desired" != "Promoted" ] && [ "$ANY" = 0 ]; then
  die "the relationship is not promoted. Promote it first (amr-promote.sh) or pass --even-if-not-promoted if you really want to end a live mirror."
fi
echo "--- server dry run ---"
kc delete "$AMR" "$NAME" -n "$NS" --dry-run=server
if [ "$ASSUME_YES" != 1 ]; then echo "Preview only. Check the output, ask the user, then re-run with --yes." >&2; exit 0; fi
kc delete "$AMR" "$NAME" -n "$NS"
