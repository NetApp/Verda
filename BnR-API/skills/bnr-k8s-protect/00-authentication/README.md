# Authentication

Every API call needs an access token. You create it from a long-lived refresh token.
See also the [NetApp Console automation documentation](https://docs.netapp.com/us-en/console-automation/).

## Set the Console API URL

```bash
export CONSOLE_API=https://cloudmanager.cloud.netapp.com
```

## Generate a refresh token

1. Open the [Refresh Token Generator](https://services.cloud.netapp.com/refresh-token) and generate a token for your Console account.
2. Store it in `REFRESH_TOKEN`. **Treat the refresh token like a password.**

```bash
export REFRESH_TOKEN="<refresh_token>"
```

## Exchange the refresh token for an access token

This call goes to the Auth0 authentication service, not to the Console API. The client identifier in the JSON input is the same constant value for all customers and is also listed in the official documentation.

```bash
export ACCESS_TOKEN=$(
curl -s -X POST "https://netapp-cloud-account.auth0.com/oauth/token" \
  -H "Content-Type: application/json" \
  -d "{
    \"grant_type\": \"refresh_token\",
    \"refresh_token\": \"${REFRESH_TOKEN}\",
    \"client_id\": \"Mu0V1ywgYteI6w1MbD15fKfVIUrNXGWC\"
  }" | jq -r .access_token
)
```

Verify that the token is set (prints the number of characters, not the token):

```bash
echo "${#ACCESS_TOKEN} characters"
```

The access token expires. If calls start returning `401`, run the exchange again.

If the refresh token is wrong or expired, the response has no `access_token` and `jq -r .access_token` prints the text `null`, which only fails later as a `401`. Check the length above: `4 characters` means the exchange failed.

### Shortcut: `bnr_renew_token`

[`env.sh.example`](env.sh.example) defines a helper that does the exchange, refuses to continue when no token comes back, and prints only the token length. `source env.sh` runs it once; run it again whenever calls return `401`:

```bash
bnr_renew_token
```

## NetApp Console local deployment (NCL)

An NCL instance has no Auth0 and no refresh token. Sign in with a Console **user** (not a service account: its token got `403` on some routes). The token is valid for 6 hours.

`CONSOLE_API` is the host root of the instance, `https://<host>`. The web app path (for example `/unified-backup-restore`) returns HTML, and the scripts stop with a hint when they get HTML instead of JSON.

```bash
export CONSOLE_API="https://<ncl_host>"
export NCL_USERNAME="<console_user>"
export NCL_PASSWORD="<password>"        # treat like a password
export CURL_OPTS="--cacert <ca.pem>"    # internal CA; -k only for tests
export ACCESS_TOKEN=$(
jq -n --arg u "${NCL_USERNAME}" --arg p "${NCL_PASSWORD}" \
    '{grant_type: "password", username: $u, password: $p}' \
  | curl ${CURL_OPTS} -sS -X POST "${CONSOLE_API}/oauth/token" \
      -H "Content-Type: application/json" --data-binary @- \
  | jq -r '.access_token // empty'
)
echo "${#ACCESS_TOKEN} characters"
```

With `NCL_USERNAME` set, `bnr_renew_token` in [`env.sh.example`](env.sh.example) does this for you. The shell helper `get_ncl_token` in `lib/bnr-common.sh` prints the token for use in scripts.

Leave `AGENT_ID` unset: the scripts read the instance's own agent ID from `GET ${CONSOLE_API}/system/about`. A made-up `X-Agent-Id` returns empty credential lists instead of an error.

## Environment variable summary

After completing [account discovery](../01-account-discovery/README.md), these variables are set. A template is in [`env.sh.example`](env.sh.example).

```bash
export CONSOLE_API="https://cloudmanager.cloud.netapp.com"
export REFRESH_TOKEN="<refresh_token>"
export ACCOUNT_ID="<accountPublicId>"
export WORKSPACE_ID="<workspacePublicId>"
export AGENT_ID="<agentID>"
export AGENT_IP="<agentIP>"
export AGENT_URL="https://${AGENT_IP}"
```
