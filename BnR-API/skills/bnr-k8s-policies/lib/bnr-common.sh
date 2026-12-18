#!/usr/bin/env bash
# Shared helpers for the BnR-API examples. Source this file:  source ../../lib/bnr-common.sh
# Requires: curl, jq

# Extra curl options for the calls made through api_get and the 06-protection-policies scripts,
# for example CURL_OPTS="-k" for the self-signed certificate of a NetApp Console local
# deployment (NCL), or CURL_OPTS="--cacert ca.pem". Split into words once.
read -r -a CURL_ARGS <<< "${CURL_OPTS:-}"

BNR_API_HINT="Check CONSOLE_API: it must be the API host (on NetApp Console local deployment the host root, not the web app's path)."

# Abort with a message if any of the named variables is unset or empty.
require_env() {
  local missing=0 v
  for v in "$@"; do
    if [ -z "${!v:-}" ]; then
      echo "ERROR: environment variable ${v} is not set" >&2
      missing=1
    fi
  done
  [ "${missing}" -eq 0 ] || exit 1
}

# Exchange REFRESH_TOKEN for an access token and print it.
# Requires REFRESH_TOKEN (see 00-authentication/). The Auth0 client ID is the same for all customers.
get_access_token() {
  require_env REFRESH_TOKEN
  curl -s -X POST "https://netapp-cloud-account.auth0.com/oauth/token" \
    -H "Content-Type: application/json" \
    -d "$(jq -n --arg rt "${REFRESH_TOKEN}" --arg cid "Mu0V1ywgYteI6w1MbD15fKfVIUrNXGWC" \
          '{grant_type: "refresh_token", refresh_token: $rt, client_id: $cid}')" \
    | jq -r .access_token
}

# NetApp Console local deployment (NCL): sign in with a Console USER and print the access token.
# POST ${CONSOLE_API}/oauth/token with {grant_type: "password", username, password}. The token is
# valid for 6 hours. Use a user token: a service-account token (BACKUP_ADMIN) got 403 on some routes.
# Requires CONSOLE_API (the host root, https://<host>), NCL_USERNAME, NCL_PASSWORD.
# The password goes to curl through stdin, not the command line. Honors CURL_OPTS.
# Prints nothing and returns 1 (reason on stderr) when no token comes back.
get_ncl_token() {
  require_env CONSOLE_API NCL_USERNAME NCL_PASSWORD
  local body token
  body=$(jq -n --arg u "${NCL_USERNAME}" --arg p "${NCL_PASSWORD}" \
        '{grant_type: "password", username: $u, password: $p}' \
    | curl ${CURL_ARGS[@]+"${CURL_ARGS[@]}"} -sS -X POST "${CONSOLE_API%/}/oauth/token" \
        -H "Content-Type: application/json" -H "Accept: application/json" --data-binary @-) || {
    echo "ERROR: POST ${CONSOLE_API%/}/oauth/token failed. Check CONSOLE_API and CURL_OPTS (internal CA: --cacert <ca.pem>)." >&2
    return 1
  }
  if ! printf '%s' "$body" | jq . >/dev/null 2>&1; then
    echo "ERROR: POST ${CONSOLE_API%/}/oauth/token returned a response that is not JSON. $BNR_API_HINT" >&2
    return 1
  fi
  token=$(printf '%s' "$body" | jq -r '.access_token // .accessToken // empty')
  if [ -z "$token" ]; then
    echo "ERROR: no access token in the response. Check NCL_USERNAME and NCL_PASSWORD." >&2
    printf '%s' "$body" | jq -r 'select(.error_description or .error) | "Server: \(.error_description // .error)"' >&2 2>/dev/null || true
    return 1
  fi
  printf '%s' "$token"
}

# Poll the Backup and Recovery object-storage list until a bucket name appears.
# Usage: wait_for_object_store "<query>" "<bucket name>" [timeout seconds]
#   query example: "provider=ONTAP_S3&credential-id=<id>" or "provider=AWS"
# Requires ACCOUNT_ID plus what api_get needs. Returns 0 when the bucket is
# listed, 1 on timeout. No job-status call is documented, so "listed" is the
# signal. BNR_POLL_INTERVAL (seconds, default 5) sets the polling interval.
wait_for_object_store() {
  local query=$1 name=$2 timeout=${3:-120} deadline found
  deadline=$((SECONDS + timeout))
  while true; do
    if found=$(api_get "/backup-recovery/organizations/${ACCOUNT_ID}/v1/object-storage?${query}" 2>/dev/null \
        | jq -r --arg n "$name" '
            (if type == "array" then . else (.items // []) end)
            | map(select(.object_store_name == $n)) | .[0].object_store_name // empty' 2>/dev/null) \
        && [ -n "$found" ]; then
      return 0
    fi
    [ "$SECONDS" -ge "$deadline" ] && return 1
    sleep "${BNR_POLL_INTERVAL:-5}"
  done
}

# GET a Console API path with the standard headers. Usage: api_get "/path" ["Name: value"]
# x-account-id is sent when ACCOUNT_ID is set, as the Console UI does. The optional
# second argument is one extra header; an empty value is ignored.
api_get() {
  require_env CONSOLE_API ACCESS_TOKEN AGENT_ID
  local args=(-sS --fail-with-body "${CONSOLE_API}$1"
    -H "Authorization: Bearer ${ACCESS_TOKEN}"
    -H "x-agent-id: ${AGENT_ID}"
    -H "Accept: application/json")
  [ -z "${ACCOUNT_ID:-}" ] || args+=(-H "x-account-id: ${ACCOUNT_ID}")
  [ -z "${2:-}" ] || args+=(-H "$2")
  curl ${CURL_ARGS[@]+"${CURL_ARGS[@]}"} "${args[@]}"
}

# Accept the alternative variable names (BEARER_TOKEN, ORG_ID, API_HOST) and
# default the API host. Call it before require_env.
bnr_env_aliases() {
  ACCESS_TOKEN="${ACCESS_TOKEN:-${BEARER_TOKEN:-}}"
  ACCOUNT_ID="${ACCOUNT_ID:-${ORG_ID:-}}"
  CONSOLE_API="${CONSOLE_API:-${API_HOST:-https://cloudmanager.cloud.netapp.com}}"
  CONSOLE_API="${CONSOLE_API%/}"
}

# Like require_env, but lists every missing variable together with its
# description, taken from the "#   VAR   description" lines in the header of the
# calling script. Usage: require_env_documented "$0" VAR...
require_env_documented() {
  local script=$1 v missing=()
  shift
  for v in "$@"; do
    [ -n "${!v:-}" ] || missing+=("$v")
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    echo "ERROR: the following environment variables must be set before running $(basename "$script"):" >&2
    for v in "${missing[@]}"; do
      echo "  $v  -  $(grep -m1 "^#   $v " "$script" | sed -E "s/^#   $v +//")" >&2
    done
    echo "Example: export ${missing[0]}=<value>" >&2
    exit 1
  fi
}

# api_get, but a failed call prints the API's error body to stderr and fails.
# Usage: body=$(api_get_or_die "/path")   (callers use set -e)
api_get_or_die() {
  local body
  body=$(api_get "$1") || {
    echo "ERROR: GET ${CONSOLE_API}$1 failed" >&2
    [ -z "$body" ] || printf '%s\n' "$body" >&2
    bnr_hint_if_not_json "$body"
    exit 1
  }
  bnr_require_json "GET ${CONSOLE_API}$1" "$body"
  printf '%s' "$body"
}

# Stop with a hint if BODY is not JSON, for example the HTML page of the Console web app that some
# front ends return with HTTP 200 for a path that is not an API route.
# Usage: bnr_require_json "GET <url>" "$body"
bnr_require_json() {
  printf '%s' "$2" | jq . >/dev/null 2>&1 && return 0
  echo "ERROR: $1 returned a response that is not JSON. $BNR_API_HINT" >&2
  printf '%s\n' "$2" | head -c 300 >&2; echo >&2
  exit 1
}

# For a failed call: print the CONSOLE_API hint when the error body is not JSON (for example the
# 404 page of a web server for a wrong CONSOLE_API). Never stops the script. Usage: bnr_hint_if_not_json "$body"
bnr_hint_if_not_json() {
  printf '%s' "${1:-}" | jq . >/dev/null 2>&1 || echo "HINT: the error response is not JSON. $BNR_API_HINT" >&2
  return 0
}

# Like bnr_require_json for a response saved in a file. An empty file is fine (some calls return
# no body). Usage: bnr_require_json_file "POST <url>" "$BODY_FILE"
bnr_require_json_file() {
  [ -s "$2" ] || return 0
  bnr_require_json "$1" "$(cat "$2")"
}

# Pretty-print a JSON response read from stdin; stop with a hint if it is not JSON.
bnr_show_json() {
  local body; body=$(cat)
  printf '%s' "$body" | jq . 2>/dev/null && return 0
  echo "ERROR: the server did not return JSON. $BNR_API_HINT" >&2
  printf '%s\n' "$body" | head -c 300 >&2; echo >&2
  exit 1
}

# NetApp Console local deployment (NCL) has no Console agent. The instance reports its own
# agent ID at GET /system/about (field agentId). If AGENT_ID is not set, read it from there.
# Silent when the lookup returns nothing (SaaS, expired token, ...): the caller's own check for
# the missing variable then reports it. Call it after bnr_env_aliases.
bnr_resolve_agent_id() {
  [ -z "${AGENT_ID:-}" ] || return 0
  { [ -n "${ACCESS_TOKEN:-}" ] && [ -n "${CONSOLE_API:-}" ]; } || return 0
  local body id
  body=$(curl ${CURL_ARGS[@]+"${CURL_ARGS[@]}"} -s -H "Authorization: Bearer ${ACCESS_TOKEN}" \
        "${CONSOLE_API}/system/about" 2>/dev/null) || body=""
  id=$(printf '%s' "$body" | jq -r '.agentId // empty' 2>/dev/null) || id=""
  if [ -n "$id" ]; then
    export AGENT_ID="$id"
  else
    echo "WARNING: could not read agentId from ${CONSOLE_API}/system/about (no usable JSON response). Set AGENT_ID, or check CONSOLE_API, ACCESS_TOKEN and CURL_OPTS. The agent lookup only works on NetApp Console local; on SaaS set AGENT_ID." >&2
  fi
  return 0
}
