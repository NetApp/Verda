#!/usr/bin/env bash
# amr-reestablish.sh - resync a failed-over relationship back to the original direction (desiredState Established).
#
# Usage:  ./amr-reestablish.sh --name NAME -n NAMESPACE --discard-destination-changes
#                              [--ignore-schedules] [--wait SECONDS] [--context C] [--yes] [--dry-run]
#
# Run it on the DESTINATION cluster, on a relationship that is Promoted. DATA LOSS: everything
# written on the destination while it was promoted is discarded and the application on the
# destination is stopped; replication from the source resumes. This is the "resync" of the
# NetApp docs (DR test, source recovered, destination changes not needed). To KEEP the
# destination changes use a reverse resync instead (amr-create.sh --reverse-of).
# --discard-destination-changes is required for a real run, in addition to --yes.
# Schedules left on the destination application (copied there during the failover) make
# volume snapshots fail: the script stops while there are any, delete or disable them first
# (--ignore-schedules overrides). Without --yes nothing changes. --wait polls for state
# Established. UNTESTED on a live cluster.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

NAME="" NS="" DISCARD=0 IGN=0 WAIT=0 ASSUME_YES=0 DRY_RUN=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    --discard-destination-changes) DISCARD=1; shift ;;
    --ignore-schedules) IGN=1; shift ;;
    --wait) need_value "$1" "${2-}"; check_uint "--wait" "$2"; WAIT=$2; shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq tridentctl-protect
[ -n "$NAME" ] && [ -n "$NS" ] || die "--name and -n NAMESPACE are required"
pargs=(patch amr "$NAME" -n "$NS" --desired-state established)
[ -z "${TP_CONTEXT:-}" ] || pargs+=(--context "$TP_CONTEXT")
patch="tridentctl-protect ${pargs[*]}"
if [ "$DRY_RUN" = 1 ]; then echo "Would run: $patch"; exit 0; fi
tp_preflight
AMR=$(qual appmirrorrelationship)
cur=$(kc get "$AMR" "$NAME" -n "$NS" -o json) || die "AppMirrorRelationship $NAME not found in namespace $NS (it lives on the destination cluster)"
desired=$(printf '%s' "$cur" | jq -r '.spec.desiredState // ""')
state=$(printf '%s' "$cur" | jq -r '.status.state // ""')
info "Context: ${TP_CONTEXT:-$(kc config current-context 2>/dev/null || echo '?')}   relationship $NS/$NAME: desired $desired, state ${state:-unknown}"
[ "$desired" = "Promoted" ] || die "the relationship is not promoted (desiredState $desired): there is nothing to resync"

# Schedules that belong to the application on this cluster break the replication snapshots.
dest_ns=$(printf '%s' "$cur" | jq -r '.spec.namespaceMapping[].destination')
sched=""
for d in $dest_ns; do
  s=$(kc get "$(qual schedule)" -n "$d" -o json 2>/dev/null | jq -r --arg n "$d" '.items[] | "\($n)/\(.metadata.name) (enabled: \(.spec.enabled // true))"' || true)
  [ -z "$s" ] || sched="$sched$s"$'\n'
done
if [ -n "$sched" ]; then
  printf 'Schedules on the destination:\n%s' "$sched" >&2
  [ "$IGN" = 1 ] || die "remove them first (tridentctl-protect delete schedule NAME -n NS, via tp-run.sh): leftover schedules make the volume snapshots of the resync fail. --ignore-schedules overrides."
fi
warn "DATA LOSS: changes made on the destination since the failover are discarded and the destination application is stopped."
echo "Command: $patch"
if [ "$ASSUME_YES" != 1 ]; then
  info "--- preview (CLI --dry-run) ---"
  tridentctl-protect "${pargs[@]}" --dry-run --output yaml || true
  info "--- end of preview ---"
  echo "Preview only. Check the output, ask the user, then re-run with --discard-destination-changes --yes." >&2
  exit 0
fi
[ "$DISCARD" = 1 ] || die "add --discard-destination-changes to confirm that the destination changes may be lost"
tridentctl-protect "${pargs[@]}"
# The CLI cannot clear spec.promotedSnapshot of an earlier planned switch: do it with kubectl.
if [ -n "$(printf '%s' "$cur" | jq -r '.spec.promotedSnapshot // empty')" ]; then
  info "Clearing the leftover spec.promotedSnapshot ..."
  kc patch "$AMR" "$NAME" -n "$NS" --type merge -p '{"spec":{"promotedSnapshot":null}}'
fi
if [ "$WAIT" -gt 0 ]; then wait_state appmirrorrelationship "$NAME" "$NS" "$WAIT" Established; exit $?; fi
info "Patched. Follow it with: ./amr-status.sh -n $NS --name $NAME --wait Established${TP_CONTEXT:+ --context $TP_CONTEXT}"
