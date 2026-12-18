#!/usr/bin/env bash
# List Kubernetes clusters discovered by NetApp Backup and Recovery.
# Usage:  ./list-clusters.sh              print id, name and state of each cluster (one JSON object each)
#         ./list-clusters.sh -h | --help  show this help
# Requires: ACCOUNT_ID, AGENT_ID, ACCESS_TOKEN; CONSOLE_API defaults to
# https://cloudmanager.cloud.netapp.com. Aliases: BEARER_TOKEN, ORG_ID, API_HOST.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../lib/bnr-common.sh
source "$(dirname "$0")/../../lib/bnr-common.sh"

case "${1:-}" in
  "")        ;;
  -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
  *)         echo "ERROR: unknown option $1. Usage: $0 [-h|--help]" >&2; exit 1 ;;
esac

bnr_env_aliases
bnr_resolve_agent_id   # NetApp Console local: agent ID from /system/about
require_env CONSOLE_API ACCOUNT_ID AGENT_ID ACCESS_TOKEN

body=$(curl ${CURL_ARGS[@]+"${CURL_ARGS[@]}"} -sS --fail-with-body --location \
  "${CONSOLE_API}/backup-recovery/organizations/${ACCOUNT_ID}/v1/workloads/k8s/clusters" \
  -H "x-agent-id: ${AGENT_ID}" \
  -H "x-account-id: ${ACCOUNT_ID}" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer ${ACCESS_TOKEN}") || {
  echo "ERROR: listing clusters failed (a 401 means the access token expired: run bnr_renew_token)" >&2
  [ -z "${body:-}" ] || printf '%s\n' "$body" >&2
  bnr_hint_if_not_json "${body:-}"
  exit 1
}
bnr_require_json "GET clusters" "$body"
printf '%s' "$body" | jq '.items[] | {id, name, state}'
