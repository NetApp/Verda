#!/usr/bin/env bash
# install-protect.sh - install or upgrade standalone Trident Protect with Helm (preview first).
#
# Usage:
#   ./install-protect.sh --cluster-name NAME [--version V] [--set k=v ...] [--values FILE]
#                        [--context C] [--yes]
#
#   --cluster-name N  name that identifies this cluster's backups and snapshots (required)
#   --version V       chart version, for example 100.2610.0 (default: newest in the Helm repo,
#                     resolved and printed so the preview and the real run use the same one)
#   --set k=v         extra Helm value (repeatable), for example vm.freeze=false
#   --values FILE     extra values file (repeatable)
#   --context C       kubectl/Helm context (always printed)
#   --yes             really install; without it only the plan and 'helm --dry-run' are shown
#
# Needs helm, kubectl and jq. Without --yes nothing on the cluster changes (it only adds the
# NetApp Helm repository to your local Helm configuration and runs 'helm repo update').
# Refuses to touch a Console-flavored release (chart name contains 'console', or
# trident-protect-connector exists): that cluster is managed by NetApp Backup and Recovery,
# and replacing it is a decision for the user (see 00-prerequisites/README.md).
# Never put credentials in --set: Secrets are created separately from environment variables.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

CLUSTER="" VERSION="" YES=0
SETS=() FILES=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --cluster-name) need_value "$1" "${2-}"; CLUSTER=$2; shift 2 ;;
    --version) need_value "$1" "${2-}"; VERSION=$2; shift 2 ;;
    --set) need_value "$1" "${2-}"; SETS+=("$2"); shift 2 ;;
    --values) need_value "$1" "${2-}"; FILES+=("$2"); shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --yes) YES=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd helm kubectl jq
[ -n "$CLUSTER" ] || die "--cluster-name is required"
check_name "--cluster-name" "$CLUSTER"
if [ "${#SETS[@]}" -gt 0 ]; then
  for s in "${SETS[@]}"; do
    case "$(lower "$s")" in
      *cbs.*|*accountid*|*agentid*|*proxyhostip*) die "Console (cbs) values are not allowed here: this script installs standalone Trident Protect" ;;
      *password*|*secret*|*token*|*key=*) die "no credentials in --set: '$s'" ;;
    esac
  done
fi

HELM_CTX=()
[ -n "${TP_CONTEXT:-}" ] && HELM_CTX=(--kube-context "$TP_CONTEXT")
NS=$TP_SYSTEM_NS
ctx="$(kc config current-context 2>/dev/null || true)"
info "kubectl context: ${TP_CONTEXT:-$ctx}"

# Existing release?
rel_json="$(helm -n "$NS" ls ${HELM_CTX[@]+"${HELM_CTX[@]}"} -o json 2>/dev/null || echo '[]')"
chart="$(printf '%s' "$rel_json" | jq -r '[.[]|select(.name=="trident-protect")][0].chart // empty')"
if [ -n "$chart" ]; then
  case "$chart" in *console*) die "release trident-protect uses the Console chart '$chart' (cluster is managed by Backup and Recovery). Not touching it. See 00-prerequisites/README.md." ;; esac
  info "existing release: $chart (this will be an upgrade)"
fi
if kc -n "$NS" get deploy trident-protect-connector >/dev/null 2>&1 && [ -z "$chart" ]; then
  die "trident-protect-connector exists in $NS but no standalone release: Console-managed cluster. Not touching it."
fi

helm repo add netapp-trident-protect https://netapp.github.io/trident-protect-helm-chart --force-update >/dev/null
helm repo update netapp-trident-protect >/dev/null
if [ -z "$VERSION" ]; then
  VERSION="$(helm search repo netapp-trident-protect/trident-protect -o json | jq -r '.[0].version')"
  [ -n "$VERSION" ] && [ "$VERSION" != null ] || die "could not resolve the newest chart version"
fi
appv="$(helm search repo netapp-trident-protect/trident-protect --version "$VERSION" -o json | jq -r '.[0].app_version // empty')"
[ -n "$appv" ] || die "chart version $VERSION not found (helm search repo netapp-trident-protect/trident-protect --versions)"

cmd=(helm upgrade --install trident-protect netapp-trident-protect/trident-protect
     --namespace "$NS" --create-namespace --version "$VERSION" --set "clusterName=$CLUSTER")
if [ "${#SETS[@]}" -gt 0 ]; then for s in "${SETS[@]}"; do cmd+=(--set "$s"); done; fi
if [ "${#FILES[@]}" -gt 0 ]; then for f in "${FILES[@]}"; do cmd+=(--values "$f"); done; fi
cmd+=(${HELM_CTX[@]+"${HELM_CTX[@]}"})

echo "--- plan ---"
echo "chart:        netapp-trident-protect/trident-protect $VERSION (app version $appv)"
echo "cluster name: $CLUSTER"
echo "namespace:    $NS"
echo "command:      ${cmd[*]}"
echo "--- helm --dry-run (nothing installed) ---"
# --dry-run=client needs Helm 3.13 or newer; older Helm only knows plain --dry-run.
if "${cmd[@]}" --dry-run=client >/dev/null 2>&1; then echo "dry run OK"
else "${cmd[@]}" --dry-run >/dev/null && echo "dry run OK"; fi
if [ "$YES" != 1 ]; then
  echo "--- end of preview ---"
  echo "Preview only. Check it, ask the user, then re-run with --yes."
  exit 0
fi
echo "Running for real ..."
"${cmd[@]}" --wait --timeout 5m
echo "Next: ./check-env.sh${TP_CONTEXT:+ --context $TP_CONTEXT}"
