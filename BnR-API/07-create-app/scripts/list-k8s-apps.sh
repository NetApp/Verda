#!/usr/bin/env bash
# List the Backup and Recovery for Kubernetes applications of the account.
# Usage:  ./list-k8s-apps.sh            one application per line: name, cluster, namespaces,
#                                       state, protection state, health, policy name
#         ./list-k8s-apps.sh --json     the raw application objects
#         ./list-k8s-apps.sh -h|--help  show this help
# Read-only. Run it before creating an application (name or namespace already registered?)
# and to see which policy protects which application. The policy name is looked up from the
# policy list by the application's policy ID.
# Requires: ACCOUNT_ID, ACCESS_TOKEN; CONSOLE_API defaults to
# https://cloudmanager.cloud.netapp.com. AGENT_ID is sent as X-Agent-Id if set.
# Aliases: BEARER_TOKEN, ORG_ID, API_HOST.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../lib/bnr-common.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/bnr-common.sh"

as_json=false
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    --json)    as_json=true; shift ;;
    *)         echo "ERROR: unknown option $1. Usage: $0 [--json] [-h|--help]" >&2; exit 1 ;;
  esac
done

bnr_env_aliases
bnr_resolve_agent_id   # NetApp Console local: agent ID from /system/about
require_env ACCOUNT_ID ACCESS_TOKEN

BASE="${CONSOLE_API}/backup-recovery/organizations/${ACCOUNT_ID}/v1/workloads/k8s"

get() {  # $1 = URL; prints the body, or stops with the server's error text
  local args=(-sS --fail-with-body "$1"
    -H "Authorization: Bearer ${ACCESS_TOKEN}"
    -H "X-Account-Id: ${ACCOUNT_ID}"
    -H "Accept: application/json") body
  [ -z "${AGENT_ID:-}" ] || args+=(-H "X-Agent-Id: ${AGENT_ID}")
  body=$(curl ${CURL_ARGS[@]+"${CURL_ARGS[@]}"} "${args[@]}") || {
    echo "ERROR: GET $1 failed (a 401 means the access token expired: run bnr_renew_token)" >&2
    [ -z "${body:-}" ] || printf '%s\n' "$body" >&2
    bnr_hint_if_not_json "${body:-}"
    exit 1
  }
  bnr_require_json "GET $1" "$body"
  printf '%s' "$body"
}

apps=$(get "${BASE}/apps")

if $as_json; then
  printf '%s\n' "$apps" | jq .
  exit 0
fi

policies=$(get "${BASE}/kubernetes/policies")

jq -r --argjson policies "$policies" '
  def list: if type == "array" then . else (.items // .apps // []) end;
  ($policies | list | map({key: (.policyId // ""), value: .policyName}) | from_entries) as $names
  | list
  | if length == 0 then "(no applications)"
    else .[]
      | [ .name,
          (.clusterName // .clusterID // "-"),
          ((.namespaces // []) | join(",")),
          (.state // "-"),
          (.protectionState // "-"),
          (if (.protectionHealthState // "") == "" then "-" else .protectionHealthState end),
          ((.policyID // .policyId // "") as $p | if $p == "" then "-" else ($names[$p] // $p) end) ]
      | @tsv end' <<<"$apps"
