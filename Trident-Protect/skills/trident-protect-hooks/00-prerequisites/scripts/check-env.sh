#!/usr/bin/env bash
# check-env.sh - read-only check that the shell can drive Trident Protect.
#
# Checks: kubectl, jq, tridentctl-protect (required; version printed, --latest compares it with
# the newest GitHub release), the kubectl context, the Trident Protect CRDs, the controller
# in the Trident Protect namespace (image tag; whether the Console connector is there; Trident
# version), and lists AppVaults, StorageClasses and
# VolumeSnapshotClasses. Changes nothing.
#
# Usage:  ./check-env.sh [--context CONTEXT] [--tp-namespace NS] [--latest]
#
# Environment:  TP_CONTEXT (same as --context), TP_SYSTEM_NAMESPACE (default trident-protect)
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --tp-namespace) need_value "$1" "${2-}"; TP_SYSTEM_NS=$2; shift 2 ;;
    --latest) CHECK_LATEST=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done

bad=0 CHECK_LATEST=${CHECK_LATEST:-0}
ok()   { echo "  ok    $*"; }
miss() { echo "  FAIL  $*"; bad=1; }

echo "Tools"
for c in kubectl jq; do
  if command -v "$c" >/dev/null 2>&1; then ok "$c"; else miss "$c not found"; fi
done
if command -v tridentctl-protect >/dev/null 2>&1; then
  have=$(tridentctl-protect version 2>/dev/null | head -1 || true)
  ok "tridentctl-protect ${have:-<version unknown>}"
  if [ "$CHECK_LATEST" = 1 ]; then
    latest=$(curl -fsS -m 15 https://api.github.com/repos/NetApp/tridentctl-protect/releases/latest 2>/dev/null | jq -r '.tag_name // empty' 2>/dev/null || true)
    if [ -z "$latest" ]; then echo "  --    could not read the latest release (no network?)"
    elif [ "${have#v}" = "${latest#v}" ]; then ok "tridentctl-protect is the latest release ($latest)"
    else miss "tridentctl-protect is $have, latest release is $latest: download it from https://github.com/NetApp/tridentctl-protect/releases"; fi
  else echo "  --    run with --latest to compare with the newest release"; fi
else
  miss "tridentctl-protect not found: install the latest release (https://github.com/NetApp/tridentctl-protect/releases) and put it in PATH"
fi
command -v kubectl >/dev/null 2>&1 || { echo "kubectl is required."; exit 1; }

echo "Cluster"
echo "  context: ${TP_CONTEXT:-$(kc config current-context 2>/dev/null || echo '<none>')}"
if kc get ns "$TP_SYSTEM_NS" >/dev/null 2>&1; then ok "namespace $TP_SYSTEM_NS"; else miss "namespace $TP_SYSTEM_NS not reachable or missing"; fi

echo "Trident Protect CRDs"
for r in appvaults applications snapshots backups schedules backuprestores backupinplacerestores \
         snapshotrestores snapshotinplacerestores exechooks exechooksruns; do
  if kc get crd "$r.protect.trident.netapp.io" >/dev/null 2>&1; then ok "$r"; else miss "$r.protect.trident.netapp.io"; fi
done

echo "Controller (namespace $TP_SYSTEM_NS)"
kc get deploy -n "$TP_SYSTEM_NS" 2>&1 | sed 's/^/  /' || true
avail="$(kc get deploy trident-protect-controller-manager -n "$TP_SYSTEM_NS" -o jsonpath='{.status.availableReplicas}/{.spec.replicas}' 2>/dev/null || true)"
case "$avail" in
  "") miss "deployment trident-protect-controller-manager not found" ;;
  0/*|/*) miss "controller not available yet ($avail ready): wait and run again" ;;
  *) if [ "${avail%/*}" = "${avail#*/}" ]; then ok "controller ready ($avail)"; else miss "controller not fully available ($avail)"; fi ;;
esac

echo "Installed versions (information; the CLI and Trident Protect versions are independent)"
img="$(kc get deploy trident-protect-controller-manager -n "$TP_SYSTEM_NS" -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || true)"
echo "  Trident Protect controller image: ${img:-<unknown>}"
if kc get deploy trident-protect-connector -n "$TP_SYSTEM_NS" >/dev/null 2>&1; then
  echo "  trident-protect-connector present: the cluster is managed by NetApp Backup and Recovery (Console). Console owns its applications, policies, AppVault and schedules; backups must use the CBS data mover."
fi
tver="$(kc get tridentorchestrator -o jsonpath='{.items[0].status.version}' 2>/dev/null || true)"
echo "  Trident (TridentOrchestrator status.version): ${tver:-<not found>}"

echo "AppVaults"
kc get "$(qual appvaults)" -n "$TP_SYSTEM_NS" 2>&1 | sed 's/^/  /' || true

echo "StorageClasses"
kc get storageclass 2>&1 | sed 's/^/  /' || true
echo "VolumeSnapshotClasses"
kc get volumesnapshotclass 2>&1 | sed 's/^/  /' || true

if [ "$bad" -ne 0 ]; then echo; echo "Problems found. Fix them before creating anything."; exit 1; fi
echo; echo "Environment looks fine."
