#!/usr/bin/env bash
# create-appvault-secret.sh - create the Secret an AppVault refers to, from environment variables.
#
# tridentctl-protect creates the AppVault itself but only takes the NAME of an existing
# Secret (--secret). This script creates that Secret in the Trident Protect namespace.
#
# Usage:
#   ./create-appvault-secret.sh --name SECRET --kind s3|azure|gcp [options]
#   ./create-appvault-secret.sh --vault-password-secret NAME [options]
#
#   --name SECRET            name of the credentials Secret
#   --kind K                 s3 (AWS, ONTAP S3, StorageGRID, generic S3) | azure | gcp
#   --vault-password-secret NAME   also create a Secret with the key VAULT_PASSWORD (value
#                            from $VAULT_PASSWORD) for 'create appvault --vault-password-secret-ref'
#   --data-mover-secret NAME also create a Secret with KOPIA_PASSWORD and RESTIC_PASSWORD
#                            (older style, AppVault spec dataMoverPasswordSecretRef)
#   --aws-profile P          s3 only: read the keys from profile P of ~/.aws/credentials (or
#                            $AWS_SHARED_CREDENTIALS_FILE) instead of the environment; the file is
#                            read locally and the values are never printed
#   --tp-namespace NS        Trident Protect namespace (default trident-protect)
#   --context C              kubectl context
#   --dry-run                print the Secret YAML with values redacted, change nothing
#
# Values come from the environment, never from flags:
#   s3     S3_ACCESS_KEY_ID, S3_SECRET_ACCESS_KEY, optional S3_SESSION_TOKEN
#   azure  AZURE_ACCOUNT_NAME (storage account name) and AZURE_ACCOUNT_KEY; the Secret holds both
#          keys, accountName and accountKey
#   gcp    GCP_CREDENTIALS_FILE (path to the service account JSON); the key in the Secret is
#          'credentials', so pass --secret NAME/credentials to tridentctl-protect
#   VAULT_PASSWORD, KOPIA_PASSWORD, RESTIC_PASSWORD for the optional password Secrets
# Keep the data mover / vault password: backups cannot be restored without it after the
# cluster is lost. Uses 'kubectl create', so an existing Secret is never overwritten.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

NAME="" KIND="" VP="" DM="" TPNS=$TP_SYSTEM_NS DRY_RUN=0 AWSP=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    --kind) need_value "$1" "${2-}"; KIND=$(lower "$2"); shift 2 ;;
    --vault-password-secret) need_value "$1" "${2-}"; VP=$2; shift 2 ;;
    --data-mover-secret) need_value "$1" "${2-}"; DM=$2; shift 2 ;;
    --aws-profile) need_value "$1" "${2-}"; AWSP=$2; shift 2 ;;
    --tp-namespace) need_value "$1" "${2-}"; TPNS=$2; shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq
if [ -n "$AWSP" ]; then
  [ "$KIND" = s3 ] || die "--aws-profile only works with --kind s3"
  credfile="${AWS_SHARED_CREDENTIALS_FILE:-$HOME/.aws/credentials}"
  [ -r "$credfile" ] || die "cannot read $credfile"
  awsval() { # awsval <key>: value of <key> in profile $AWSP, CR and quotes removed
    awk -v p="[$AWSP]" -v k="$1" '
      { sub(/\r$/, "") }
      $0 == p { f = 1; next }
      /^\[/ { f = 0 }
      f { n = index($0, "="); if (n) { key = substr($0, 1, n - 1); gsub(/[ \t]/, "", key)
          if (key == k) { v = substr($0, n + 1); gsub(/^[ \t"\x27]+|[ \t"\x27]+$/, "", v); print v; exit } } }' "$credfile"
  }
  S3_ACCESS_KEY_ID="$(awsval aws_access_key_id)"
  S3_SECRET_ACCESS_KEY="$(awsval aws_secret_access_key)"
  S3_SESSION_TOKEN="$(awsval aws_session_token)"
  [ -n "$S3_ACCESS_KEY_ID" ] && [ -n "$S3_SECRET_ACCESS_KEY" ] || die "profile [$AWSP] in $credfile has no aws_access_key_id / aws_secret_access_key"
  info "using profile [$AWSP] from $credfile"
fi
[ -n "$NAME$VP$DM" ] || die "nothing to create: give --name/--kind, --vault-password-secret or --data-mover-secret"
if [ -n "$NAME" ]; then
  check_name "Secret name" "$NAME"
  case "$KIND" in
    s3)    [ -n "${S3_ACCESS_KEY_ID:-}" ] && [ -n "${S3_SECRET_ACCESS_KEY:-}" ] || die "set S3_ACCESS_KEY_ID and S3_SECRET_ACCESS_KEY in your environment" ;;
    azure) [ -n "${AZURE_ACCOUNT_KEY:-}" ] && [ -n "${AZURE_ACCOUNT_NAME:-}" ] || die "set AZURE_ACCOUNT_NAME (storage account name) and AZURE_ACCOUNT_KEY in your environment" ;;
    gcp)   [ -n "${GCP_CREDENTIALS_FILE:-}" ] && [ -r "${GCP_CREDENTIALS_FILE:-}" ] || die "set GCP_CREDENTIALS_FILE to the readable service account JSON file" ;;
    *) die "--kind must be s3, azure or gcp" ;;
  esac
fi
if [ -n "$VP" ]; then check_name "Vault password secret name" "$VP"; [ -n "${VAULT_PASSWORD:-}" ] || die "set VAULT_PASSWORD in your environment"; fi
if [ -n "$DM" ]; then
  check_name "Data mover secret name" "$DM"
  [ -n "${KOPIA_PASSWORD:-}" ] && [ -n "${RESTIC_PASSWORD:-}" ] || die "set KOPIA_PASSWORD and RESTIC_PASSWORD in your environment"
fi

kv() { if [ "$3" = 1 ]; then printf '  %s: "<redacted>"\n' "$1"; else printf '  %s: %s\n' "$1" "$(json_q "$2")"; fi; }
head_() { printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: %s\n  namespace: %s\ntype: Opaque\nstringData:\n' "$1" "$TPNS"; }
cred_yaml() {
  head_ "$NAME"
  case "$KIND" in
    s3) kv accessKeyID "$S3_ACCESS_KEY_ID" "$1"; kv secretAccessKey "$S3_SECRET_ACCESS_KEY" "$1"
        [ -z "${S3_SESSION_TOKEN:-}" ] || kv sessionToken "$S3_SESSION_TOKEN" "$1" ;;
    azure) kv accountName "$AZURE_ACCOUNT_NAME" 0; kv accountKey "$AZURE_ACCOUNT_KEY" "$1" ;;
    gcp) if [ "$1" = 1 ]; then kv credentials "" 1; else kv credentials "$(cat "$GCP_CREDENTIALS_FILE")" 0; fi ;;
  esac
}
vp_yaml() { head_ "$VP"; kv VAULT_PASSWORD "$VAULT_PASSWORD" "$1"; }
dm_yaml() { head_ "$DM"; kv KOPIA_PASSWORD "$KOPIA_PASSWORD" "$1"; kv RESTIC_PASSWORD "$RESTIC_PASSWORD" "$1"; }

tp_preflight
if [ "$DRY_RUN" = 1 ]; then
  [ -z "$NAME" ] || { cred_yaml 1; echo '---'; }
  [ -z "$VP" ] || { vp_yaml 1; echo '---'; }
  [ -z "$DM" ] || { dm_yaml 1; echo '---'; }
  info "Dry run: nothing was created."; exit 0
fi
[ -z "$NAME" ] || { submit_yaml create "$(cred_yaml 0)" >/dev/null; info "Secret $NAME created in $TPNS"; }
[ -z "$VP" ] || { submit_yaml create "$(vp_yaml 0)" >/dev/null; info "Secret $VP created in $TPNS"; }
[ -z "$DM" ] || { submit_yaml create "$(dm_yaml 0)" >/dev/null; info "Secret $DM created in $TPNS"; }
