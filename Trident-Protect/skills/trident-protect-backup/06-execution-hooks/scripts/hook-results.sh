#!/usr/bin/env bash
# hook-results.sh - show what the execution hooks did during a snapshot, backup or restore.
#
# Usage:
#   ./hook-results.sh --kind KIND --name NAME -n NAMESPACE [--events]
#
#   --kind K    snapshot | backup | backuprestore | backupinplacerestore | snapshotrestore |
#               snapshotinplacerestore
#   --events    also show the Kubernetes events of the object
#
# Hook failures are SOFT: the operation can show Completed while a hook failed. Warnings and
# the script's stdout/stderr and exit code are recorded in the status of the operation's CR,
# so look here, not only at the state. Prints every status field whose name or content
# mentions "hook", plus the overall state.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

KIND="" NAME="" NS="" EVENTS=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --kind) need_value "$1" "${2-}"; KIND=$(lower "$2"); shift 2 ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    --events) EVENTS=1; shift ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq
[ -n "$KIND" ] && [ -n "$NAME" ] && [ -n "$NS" ] || die "--kind, --name and -n NAMESPACE are required"
obj=$(kc get "$(qual "$KIND")" "$NAME" -n "$NS" -o json)
echo "state: $(printf '%s' "$obj" | jq -r '.status.state // "unknown"')"
printf '%s' "$obj" | jq '
  (.status // {}) as $s
  | ($s | with_entries(select((.key | test("hook"; "i")) or (.value | tostring | test("hook"; "i")))))
  | if . == {} then "no hook information in .status" else . end'
if [ "$EVENTS" = 1 ]; then kc get events -n "$NS" --field-selector "involvedObject.name=$NAME"; fi
