#!/usr/bin/env bash
# set-schedule-enabled.sh - pause or resume a schedule (spec.enabled).
#
# Usage:  ./set-schedule-enabled.sh --name NAME -n NAMESPACE --enabled true|false [--context C] [--dry-run]
#
# A paused schedule creates nothing new; existing snapshots and backups stay. In-place
# restores pause and resume enabled schedules themselves.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

NAME="" NS="" EN="" DRY_RUN=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    --enabled) need_value "$1" "${2-}"; EN=$(lower "$2"); shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl
[ -n "$NAME" ] && [ -n "$NS" ] || die "--name and -n NAMESPACE are required"
case "$EN" in true|false) ;; *) die "--enabled must be true or false" ;; esac
tp_preflight
tp_require_exists schedule "$NAME" "$NS"
if [ "$DRY_RUN" = 1 ]; then echo "Would set schedule/$NAME in $NS: spec.enabled=$EN"; exit 0; fi
kc patch "$(qual schedule)" "$NAME" -n "$NS" --type merge -p "{\"spec\":{\"enabled\":$EN}}"
