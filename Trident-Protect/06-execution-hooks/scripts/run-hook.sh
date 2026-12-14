#!/usr/bin/env bash
# run-hook.sh - run the hooks of an application by hand against an existing backup or snapshot.
#
# Live-tested on Trident Protect 26.10 (PostgreSQL snapshot hooks, 2026-12-14). Documented by NetApp as two steps:
# a ResourceBackup (which points at the archive) and an ExecHooksRun (which runs the hooks of one action and stage
# against it). The hooks of the application are NOT triggered by anything else while you use this.
#
# Usage:
#   ./run-hook.sh --app APP -n NAMESPACE --source backup|snapshot:NAME --action ACTION --stage pre|post --yes
#
#   --source KIND:NAME   the Backup or Snapshot (in -n) whose archive is used,
#                        e.g. backup:nightly-20261209 or snapshot:snap-shop-1
#   --action A           snapshot | backup | restore | failover
#   --stage S            pre | post: only the hooks of that stage run
#   --wait [SECONDS]     poll the ExecHooksRun and show the result (default 300)
#   --dry-run            print both CRs, create nothing
#
# THIS EXECUTES HOOK SCRIPTS IN THE APPLICATION'S CONTAINERS (it can quiesce a database).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

APP="" NS="" SRC="" ACTION="" STAGE="" WAIT=0 TIMEOUT=300 ASSUME_YES=0 DRY_RUN=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --app) need_value "$1" "${2-}"; APP=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    --source) need_value "$1" "${2-}"; SRC=$2; shift 2 ;;
    --action) need_value "$1" "${2-}"; ACTION=$(lower "$2"); shift 2 ;;
    --stage) need_value "$1" "${2-}"; STAGE=$(lower "$2"); shift 2 ;;
    --wait) WAIT=1; case "${2-}" in ""|-*) shift ;; *) TIMEOUT=$2; shift 2 ;; esac ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq
[ -n "$APP" ] && [ -n "$NS" ] && [ -n "$SRC" ] && [ -n "$ACTION" ] && [ -n "$STAGE" ] || die "--app, -n, --source, --action and --stage are required"
case "$SRC" in backup:*|snapshot:*) ;; *) die "--source must look like backup:NAME or snapshot:NAME" ;; esac
SRC_KIND=${SRC%%:*}; SRC_NAME=${SRC#*:}
case "$ACTION" in snapshot) A=Snapshot ;; backup) A=Backup ;; restore) A=Restore ;; failover) A=Failover ;; *) die "--action must be snapshot, backup, restore or failover" ;; esac
case "$STAGE" in pre) S=Pre ;; post) S=Post ;; *) die "--stage must be pre or post" ;; esac

tp_preflight
tp_require_exists application "$APP" "$NS"
rc=0; obj=$(kc get "$(qual "$SRC_KIND")" "$SRC_NAME" -n "$NS" -o json 2>&1) || rc=$?
if [ "$rc" -ne 0 ]; then
  [ "$DRY_RUN" = 1 ] || die "cannot read $SRC_KIND/$SRC_NAME in $NS: $obj"
  warn "cannot read $SRC_KIND/$SRC_NAME ($obj); using placeholders"
  VAULT="<appvault>"; APATH="<appArchivePath>"
else
  VAULT=$(printf '%s' "$obj" | jq -r '.spec.appVaultRef'); APATH=$(printf '%s' "$obj" | jq -r '.status.appArchivePath // empty')
  [ -n "$APATH" ] || die "$SRC_KIND/$SRC_NAME has no appArchivePath yet"
fi
ts=$(date -u +%Y%m%d-%H%M%S)
RB="hookrun-rb-$ts"; RUN="hookrun-$ts"
rb_yaml=$(printf 'apiVersion: %s\nkind: ResourceBackup\nmetadata:\n  name: %s\n  namespace: %s\nspec:\n  applicationRef: %s\n  appVaultRef: %s\n  appArchivePath: %s\n' \
  "$TP_API_VERSION" "$RB" "$NS" "$APP" "$VAULT" "$(json_q "$APATH")")
run_yaml=$(printf 'apiVersion: %s\nkind: ExecHooksRun\nmetadata:\n  name: %s\n  namespace: %s\nspec:\n  applicationRef: %s\n  appVaultRef: %s\n  appArchivePath: %s\n  stage: %s\n  action: %s\n' \
  "$TP_API_VERSION" "$RUN" "$NS" "$APP" "$VAULT" "$(json_q "$APATH")" "$S" "$A")

echo "Will run the $S-$A hooks of $APP in $NS against $SRC_KIND/$SRC_NAME."
require_yes "This executes hook scripts in the application's containers."
submit_yaml create "$rb_yaml"
if [ "$DRY_RUN" = 1 ]; then
  echo '---'
else
  # The ExecHooksRun reads the resources from the ResourceBackup (its job downloads them from the
  # archive, about 10 s). Created before that, it finds no matching containers and does nothing.
  info "Waiting for ResourceBackup/$RB to complete (up to 120 s) ..."
  rb_deadline=$((SECONDS + 120)); rb_state=""
  while [ "$SECONDS" -lt "$rb_deadline" ]; do
    rb_state=$(kc get "$(qual resourcebackup)" "$RB" -n "$NS" -o jsonpath='{.status.state}' 2>/dev/null || true)
    case "$rb_state" in Completed) break ;; Failed|Error) die "ResourceBackup/$RB is $rb_state" ;; esac
    sleep 2
  done
  [ "$rb_state" = Completed ] || die "ResourceBackup/$RB did not complete in 120 s (state: ${rb_state:-unknown})"
fi
submit_yaml create "$run_yaml"
if [ "$DRY_RUN" = 1 ]; then info "Dry run: nothing was created."; exit 0; fi
if [ "$WAIT" = 1 ]; then
  deadline=$((SECONDS + TIMEOUT))
  while [ "$SECONDS" -lt "$deadline" ]; do
    st=$(kc get "$(qual exechooksrun)" "$RUN" -n "$NS" -o jsonpath='{.status.state}' 2>/dev/null || true)
    case "$st" in Completed|Failed|Error) break ;; esac
    sleep 5
  done
  kc describe "$(qual exechooksrun)" "$RUN" -n "$NS"
fi
info "Created ResourceBackup/$RB and ExecHooksRun/$RUN in $NS. Clean up when done with: kubectl delete exechooksruns.$TP_GROUP/$RUN resourcebackups.$TP_GROUP/$RB -n $NS"
