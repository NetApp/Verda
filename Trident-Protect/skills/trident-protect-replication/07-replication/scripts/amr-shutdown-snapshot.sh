#!/usr/bin/env bash
# amr-shutdown-snapshot.sh - take a ShutdownSnapshot of the SOURCE application for a planned switch (reverse / failback).
#
# Usage:  ./amr-shutdown-snapshot.sh --name NAME --app APP --appvault VAULT -n APPNS
#                                   [--ignore-schedules] [--wait SECONDS]
#                                   [--completion-timeout T] [--skip-unsupported-pvc] [--reclaim-policy P] [--context C] [--yes] [--dry-run]
#
# Run it on the cluster where the application is currently the SOURCE. The ShutdownSnapshot
# snapshots the Kubernetes resources, STOPS the application's pods (PVCs and PVs stay),
# snapshots the volumes and replicates them: that is DOWNTIME. Use it for "reverse application
# replication direction" and for failback. Disable the source's schedules first (they are
# checked: the script stops while an enabled schedule exists for the application, unless
# --ignore-schedules; pause one with 04-schedules/scripts/set-schedule-enabled.sh).
# After it completes the script prints the archive path and its BASENAME, which is the value
# for amr-promote.sh --snapshot on the other cluster. Runs 'tridentctl-protect create shutdownsnapshot'. Without --yes it only prints the
# object (CLI --dry-run). --wait (default 900) is how long to wait for completion.
# UNTESTED on a live cluster.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

NAME="" APP="" VAULT="" NS="" IGN=0 WAIT=900 ASSUME_YES=0 DRY_RUN=0
EXTRA=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    --app) need_value "$1" "${2-}"; APP=$2; shift 2 ;;
    --appvault) need_value "$1" "${2-}"; VAULT=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    --ignore-schedules) IGN=1; shift ;;
    --completion-timeout) need_value "$1" "${2-}"; EXTRA+=(--completion-timeout "$2"); shift 2 ;;
    --skip-unsupported-pvc) EXTRA+=(--skip-unsupported-pvc); shift ;;
    --reclaim-policy) need_value "$1" "${2-}"; EXTRA+=(--reclaim-policy "$2"); shift 2 ;;
    --wait) need_value "$1" "${2-}"; check_uint "--wait" "$2"; WAIT=$2; shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq tridentctl-protect
[ -n "$NAME" ] && [ -n "$APP" ] && [ -n "$VAULT" ] && [ -n "$NS" ] || die "--name, --app, --appvault and -n APPNS are required"
check_name "--name" "$NAME"

if [ "$DRY_RUN" = 0 ]; then
  tp_preflight
  tp_require_exists application "$APP" "$NS"
  tp_require_exists appvault "$VAULT" "$TP_SYSTEM_NS"
  en=$(kc get "$(qual schedule)" -n "$NS" -o json | jq -r --arg a "$APP" '.items[] | select(.spec.applicationRef==$a and (.spec.enabled // true)) | .metadata.name')
  if [ -n "$en" ]; then
    printf 'Enabled schedules for %s: %s\n' "$APP" "$(printf '%s' "$en" | tr '\n' ' ')" >&2
    [ "$IGN" = 1 ] || die "disable them first (set-schedule-enabled.sh --name S -n $NS --enabled false): a schedule firing during the shutdown snapshot breaks the switch. --ignore-schedules overrides."
  fi
fi
warn "This STOPS the pods of application $APP in $NS (downtime) until the application is started again on the other side."
args=(create shutdownsnapshot "$NAME" --app "$APP" --appvault "$VAULT" -n "$NS")
[ -z "${TP_CONTEXT:-}" ] || args+=(--context "$TP_CONTEXT")
[ "${#EXTRA[@]}" -eq 0 ] || args+=("${EXTRA[@]}")
info "--- preview (nothing sent yet) ---"
tridentctl-protect "${args[@]}" --dry-run --output yaml
info "--- end of preview ---"
if [ "$ASSUME_YES" != 1 ] || [ "$DRY_RUN" = 1 ]; then
  info "Preview only. Check the output, ask the user, then re-run with --yes."
  exit 0
fi
tridentctl-protect "${args[@]}"

rc=0
wait_state shutdownsnapshot "$NAME" "$NS" "$WAIT" Completed || rc=$?
if [ "$rc" -ne 0 ]; then die "the ShutdownSnapshot is not Completed (see above). Check: kubectl describe $(qual shutdownsnapshot) $NAME -n $NS"; fi
path=$(kc get "$(qual shutdownsnapshot)" "$NAME" -n "$NS" -o jsonpath='{.status.appArchivePath}')
[ -n "$path" ] || die "the ShutdownSnapshot has no .status.appArchivePath"
echo "appArchivePath: $path"
echo "basename (use as: amr-promote.sh --snapshot): ${path##*/}"
