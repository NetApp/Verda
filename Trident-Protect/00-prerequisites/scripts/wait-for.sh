#!/usr/bin/env bash
# wait-for.sh - wait until a Trident Protect CR reports its final state.
#
# Usage:
#   ./wait-for.sh --kind KIND --name NAME [-n NAMESPACE] [--timeout SECONDS] [--ok REGEX] [--context C]
#
#   --kind K      snapshot | backup | backuprestore | backupinplacerestore | snapshotrestore |
#                 snapshotinplacerestore | appvault | schedule ... (any protect.trident.netapp.io kind)
#   -n NS         the CR's namespace (default trident-protect, which is where AppVaults live)
#   --timeout S   give up after S seconds (default 600; backups and restores can take hours)
#   --ok REGEX    states that count as success (default Completed; use 'Available' for AppVaults)
#
# Polls .status.state with kubectl. Exit 0 = success, 1 = Failed/Error, 2 = timeout (the
# operation may still be running: that is not a failure). Read-only.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

KIND="" NAME="" NS=$TP_SYSTEM_NS TIMEOUT=600 OK=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --kind) need_value "$1" "${2-}"; KIND=$2; shift 2 ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    --timeout) need_value "$1" "${2-}"; check_uint "--timeout" "$2"; TIMEOUT=$2; shift 2 ;;
    --ok) need_value "$1" "${2-}"; OK=$2; shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl
[ -n "$KIND" ] || die "--kind is required"
[ -n "$NAME" ] || die "--name is required"
[ -n "$OK" ] || { case "$KIND" in appvault|appvaults) OK='Available|Completed' ;; *) OK=Completed ;; esac; }
rc=0
wait_state "$KIND" "$NAME" "$NS" "$TIMEOUT" "$OK" || rc=$?
exit "$rc"
