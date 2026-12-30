# Protection policies

Create Backup and Recovery for Kubernetes **protection policies** through the NetApp Console API instead of the Console UI.

Prerequisites: [authentication](../00-authentication/README.md) and [account discovery](../01-account-discovery/README.md) completed. The backup target must already exist: the credential ([credentials and targets](../02-credentials-and-targets/README.md)) and the bucket or storage account ([create a backup target](../04-create-backup-target/README.md)). For `disk-to-disk` and `3-2-1-fanout`, the secondary ONTAP system must be on the canvas, see [add an ONTAP cluster to the canvas](../03-add-ontap-to-canvas/README.md). `ACCOUNT_ID` must be the organization ID (a UUID).

## Policy types and targets

| Policy type | What it creates |
| ----------- | --------------- |
| `local-snapshot` | Snapshots on the cluster's primary storage only |
| `disk-to-object` | Snapshots plus backups to object storage |
| `disk-to-disk` | Snapshots plus replication to a secondary ONTAP system |
| `3-2-1-fanout` | Snapshots, replication to a secondary ONTAP system and backups to object storage |

Backup targets: `azure`, `aws`, `ontap-s3`, `sgws` (StorageGRID), `s3-compatible` (any other S3-compatible store; the API calls it `generic-s3`).

## Quick start

```bash
cd scripts

# Show the variables a combination needs
./create-k8s-policy.sh azure 3-2-1-fanout --vars

export AZURE_SUBSCRIPTION_ID="<subscription_id>"
export AZURE_RG="<resource_group>"
export AZURE_STORAGE_ACCOUNT="<storage_account>"
export TARGET_SYSTEM_NAME="<secondary_ontap_system_name>"

./create-k8s-policy.sh azure 3-2-1-fanout --policy-name "<policy_name>"
```

Add `--dry-run` to print the request body without creating the policy. The read-only lookups (credentials, buckets, secondary system) still run, so the API variables are needed.

Only `--policy-name` is mandatory on the command line. Everything else comes from environment variables or optional flags. Run `./create-k8s-policy.sh -h` for all options.

## Required variables

All combinations need `CONSOLE_API` (optional, defaults to `https://cloudmanager.cloud.netapp.com`), `ACCOUNT_ID`, `AGENT_ID` (on NetApp Console local deployment optional, see below) and `ACCESS_TOKEN`. `CURL_OPTS` adds options to the curl calls, for example `-k` for a self-signed certificate. `BEARER_TOKEN`, `ORG_ID` and `API_HOST` are accepted as aliases for `ACCESS_TOKEN`, `ACCOUNT_ID` and `CONSOLE_API`. In addition:

| Target | Variables |
| ------ | --------- |
| `azure` | `AZURE_SUBSCRIPTION_ID`, `AZURE_RG`, `AZURE_STORAGE_ACCOUNT` |
| `aws` | `AWS_ACCOUNT_ID`, `AWS_BACKUP_TARGET` (bucket name) |
| `ontap-s3` | `ONTAP_CRED_NAME`, `ONTAP_BUCKET_NAME` (credential and server address are looked up) |
| `sgws` | `SGWS_CRED_NAME`, `SGWS_BUCKET_NAME` (credential ID and server address are looked up) |
| `s3-compatible` | `S3COMPAT_CRED_NAME`, `S3COMPAT_BUCKET_NAME` (server address is looked up from the credential) |
| `disk-to-disk`, `3-2-1-fanout` | `TARGET_SYSTEM_NAME`, or `SECONDARY_TARGET` (see below) |

## Schedules and retention

Defaults match the Console UI: hourly (every hour, keep 3) and daily (00:00, keep 3). Weekly and monthly schedules are optional.

```bash
./create-k8s-policy.sh aws disk-to-object --policy-name "<policy_name>" \
  --hourly-retention 6 --daily-at 02:00 --weekly --weekly-retention 8
```

Retention of replicas and object store copies can be set separately (`--secondary-*-retention`, `--object-*-retention`) or together (`--replica-*-retention`).

## Choosing the secondary ONTAP system

For `disk-to-disk` and `3-2-1-fanout`, the scripts look up the system, SVM and aggregate. Set `TARGET_SYSTEM_NAME` for the common case. If the system has more than one SVM or aggregate, list the choices and copy one entry exactly as the Console drop-down shows it:

```bash
./create-k8s-policy.sh --list-secondary-targets
# or, in the same form as the create command:
./create-k8s-policy.sh azure 3-2-1-fanout --list-secondary-targets
export SECONDARY_TARGET="<system> | <svm> | <aggregate>"
```

## Scripts

| Script | Purpose |
| ------ | ------- |
| [`create-k8s-policy.sh`](scripts/create-k8s-policy.sh) | Wrapper: picks the right script for target and type, validates options |
| `<target>-<n>-<type>.sh` | One script per target and policy type, usable on its own with `--policy-name` |
| [`list-k8s-policies.sh`](scripts/list-k8s-policies.sh) | List the policies (policyId, name, type, object target as `provider:bucket`, secondary system); `--json` for the raw objects. Read-only; wraps the call in "Verify" below, tested with a mocked API only |
| [`delete-k8s-policy.sh`](scripts/delete-k8s-policy.sh) | Delete a policy by its `policyId`; asks for confirmation unless `--yes` is given; `--dry-run` previews |

Each script documents its variables in its header and stops with a list of any that are missing.

## Delete a policy

```bash
./delete-k8s-policy.sh <policyId>
```

Add `--dry-run` to print the DELETE request without sending it.

The server may refuse to delete a policy that is still assigned to protected applications. Tested 2026-11-17: the confirmation prompt, `--yes` and `--dry-run` work, and deleting a policy that no application uses returns HTTP 204. Deleting a policy that is still assigned to an application was not tested, so delete or unprotect the applications first.

## Verify

```bash
curl -sS "${CONSOLE_API}/backup-recovery/organizations/${ACCOUNT_ID}/v1/workloads/k8s/kubernetes/policies" \
  -H "Authorization: Bearer ${ACCESS_TOKEN}" \
  -H "X-Account-Id: ${ACCOUNT_ID}" \
  | jq '.[] | {policyId, policyName, backupArchitectureType}'
```

The call returns an array of all policies. The create call returns the new `policyId`, which you can also use with `delete-k8s-policy.sh`. The policy also appears in the Console under Backup and Recovery, Kubernetes, Policies.

## NetApp Console local deployment (NCL)

The policy scripts also work against a NetApp Console local deployment instead of the SaaS Console. Differences:

| Topic | SaaS | NCL |
| ----- | ---- | --- |
| `CONSOLE_API` | `https://cloudmanager.cloud.netapp.com` (default) or `https://api.bluexp.netapp.com` | `https://<host>`, the host root. Do not append the path of the web app (for example `/unified-backup-restore`): it returns an HTML page, not the API |
| Access token | Refresh token exchanged at Auth0 (`bnr_renew_token`) | `POST https://<host>/oauth/token` with a local user (`grant_type: password`) |
| Token type | Any | Use a **user token**. A service-account token was refused (403) on the lookup routes in our test |
| `AGENT_ID` | Console agent ID | The instance's agent ID, returned by `GET <host>/system/about` (field `agentId`). The scripts read it from there when `AGENT_ID` is unset. A dummy value returns empty credential lists |
| Certificate | Public CA | Often an internal CA: set `CURL_OPTS="--cacert <ca.pem>"`. `CURL_OPTS=-k` skips verification and is for tests only |

```bash
export CONSOLE_API="https://<host>"
read -r -s -p "password: " NCL_PW; echo
export ACCESS_TOKEN=$(curl -sS -X POST "${CONSOLE_API}/oauth/token" -H 'Content-Type: application/json' \
  -d "$(jq -n --arg u "<username>" --arg p "$NCL_PW" '{grant_type:"password",username:$u,password:$p}')" | jq -r .access_token)
echo "${#ACCESS_TOKEN} characters"   # a token has well over 100; 4 means the call failed
export ACCOUNT_ID="<organization_id>"
# AGENT_ID is looked up automatically. To set it yourself:
# export AGENT_ID=$(curl -sS "${CONSOLE_API}/system/about" -H "Authorization: Bearer ${ACCESS_TOKEN}" | jq -r .agentId)
```

Then run the same commands as above. If a call returns a page of HTML instead of JSON, the scripts stop and say so: check `CONSOLE_API`.

## Security notes

The scripts do not separate duties. A token that can run `create-k8s-policy.sh` can also run `delete-k8s-policy.sh`, because the token carries the role of the user or service account behind it. The confirmation prompt of the delete script protects against typos, not against misuse, and `--yes` removes it.

On the SaaS Console, the refresh token is long-lived: whoever can read it can mint access tokens, and create and delete policies, until it is revoked. On NetApp Console local, the user token lasts 6 hours, but the password used to request it is worth more than the token.

- **Keep the refresh token out of general pipeline variables.** Store it in a secret store, or in masked variables that only a protected branch or a dedicated job can read. Let that job exchange it for a short-lived access token and pass only the access token to the scripts. Do not print tokens in job logs.
- **Use a dedicated service account or user** for the pipeline, with the narrowest role that works (BACKUP_ADMIN was the narrowest sensible role we found; BACKUP_VIEWER is enough for `list-k8s-policies.sh`). We did not test whether a role exists that can create but not delete policies.
- **Separate create and delete.** Run them as separate jobs with separate credentials where your roles allow it. Restrict who can start the delete job, and do not pass `--yes` by default.
- **Do not skip certificate checks in production.** `CURL_OPTS=-k` is for tests. Use `CURL_OPTS="--cacert <ca.pem>"`.
- **Do not commit tokens, passwords or client secrets.** Use `read -r -s` for passwords so they stay out of the shell history.

## Tested with

Tested live against the targets and policy types below, with the Console as of 2026-10-29 and Trident Protect 26.06.

| Target | local-snapshot | disk-to-object | disk-to-disk | 3-2-1-fanout |
| ------ | -------------- | -------------- | ------------ | ------------ |
| azure | Tested | Tested | Tested | Tested |
| aws | Tested | Tested | Tested | Tested |
| ontap-s3 | Tested | Tested | Tested | Tested |
| sgws | Untested | Untested | Untested | Untested |
| s3-compatible | Dry-run only | Dry-run only | Dry-run only | Tested (2026-11-18, again 2026-12-18) |

Retested live on 2026-11-16 for ONTAP S3 (all four policy types) with Trident Protect 100.2610.1. For `disk-to-disk` and `3-2-1-fanout` the secondary system was the ONTAP cluster that also hosts the S3 server, using a different SVM (`SECONDARY_TARGET` from `--list-secondary-targets`); the API accepted it. The system had several SVMs and aggregates, so `SECONDARY_TARGET` was used instead of `TARGET_SYSTEM_NAME`.

AWS S3 (all four policy types) was retested live on 2026-11-17 against a bucket created with `create-aws-s3-bucket.sh`. For `disk-to-disk` and `3-2-1-fanout` the secondary ONTAP system was still on the canvas but not reachable from the agent: the API accepted the policies anyway, so reachability is not checked when a policy is created; a problem would show up when the first backup runs.

Request bodies for all combinations were compared with the payloads the Console UI sends. Weekly and monthly schedules (`--weekly --monthly`, ONTAP S3 3-2-1 fan-out) and `--secondary-target` were tested live on 2026-12-17 against the Console release of 17 November 2026, with `CONSOLE_API` set to `https://cloudmanager.cloud.netapp.com`. `--partial-backup true`, `--retry-count`, `--retry-after` and the hourly, daily and object retention flags were tested live on 2026-12-18 (S3-compatible `disk-to-object`): the Console stored and returned the values. A backup run with partial backup enabled, `--secondary-*-retention` and `--replica-*-retention` are untested.

**NetApp Console local deployment (NCL) 5.1.0, build 8561, tested 2026-12-17:** ONTAP S3 (`sm_s3_user`) and StorageGRID with all four policy types: create, list, delete, and the credential, bucket and secondary-system lookups, with a user token. For StorageGRID, `storageGridID` is the credential's `credential_uuid`, which matches the request body the NCL UI sends. S3-compatible on NCL (all four policy types, with `--secondary-target`; credential and bucket created with the section 02 and 04 scripts) was tested on 2026-12-18. Azure and AWS on NCL are untested. The scripts do not assign policies to applications, so Trident Protect is not involved in these tests.

The `s3-compatible` scripts were written from the request body the Console UI sent for a 3-2-1 fan-out policy (provider `generic-s3`, bucket and server address only, no credential ID). `--dry-run` bodies were checked against it. Live test 2026-11-18 with an OVH Object Storage bucket (`s3.rbx.io.cloud.ovh.net`): `3-2-1-fanout` returned a `policyId` and the response contained the same `generic-s3` blocks (the API added `connectorID`). The other three types use the same provider block but were not run live. A first backup with this policy then completed (snapshot, replication to the secondary ONTAP system and the copy to the OVH bucket; app `Protected`, about 8 minutes for a small namespace).

**AWS, observed 2026-12-03/04, resolved 2026-12-09:** with chart `100.2611.0-console`, an application protected with an AWS `disk-to-object` policy for a bucket in `eu-central-1` never started a backup. The AppVault used the global endpoint `s3.amazonaws.com` and the controller log repeated "The bucket you are attempting to access must be addressed using the specified endpoint". The cause was missing S3 permissions of the IAM user behind the AWS credential, not the script payload and not the region. With a corrected policy the same flow worked on 2026-12-09 with chart `100.2611.0-console` (bucket created with `create-aws-s3-bucket.sh`, then repeated with a bucket created in the AWS console): `Protected` after about 4 minutes, and the first scheduled hourly backup (incremental) completed. The AppVault for an `eu-central-1` bucket was `Available` with the same global endpoint once the permissions were right. A related Console issue, ASTRACTL-38714 (the policy dialog lists no AWS backup targets), was not rechecked.

**AWS IAM permissions (observed 2026-12-08/09).** A denied S3 call does not show up as a permission error on the cluster. Trident Protect reports "Failed to backup System <ontap system>", or ONTAP rejects the SnapMirror call with "Object store configuration ... does not exist", because the service skipped creating the cloud target. The real denial is in `cloudmanager_cbs.log` on the agent ("not authorized to perform s3:GetBucketLocation", "s3:GetBucketPolicy", "Error listing buckets for AWS_S3"). What the IAM user needed:

- `s3:ListAllMyBuckets` with `"Resource": "*"`. It is an account-level action; scoped to `netapp-backup-*` it never matches, the Console cannot list buckets, and the service did not create the ONTAP cloud target.
- `ec2:DescribeRegions` on `*` (the Console and `--list-regions` need it for the region list).
- On `arn:aws:s3:::netapp-backup-*`: `s3:CreateBucket`, `s3:GetBucketLocation`, `s3:GetBucketPolicy`, `s3:PutBucketPolicy`, `s3:PutBucketOwnershipControls` and the other bucket-level actions of the NetApp documentation (versioning, lifecycle, tagging, encryption, public access block, object lock). Object lock bucket actions belong on the bucket ARN, not on `.../*`.
- On `arn:aws:s3:::netapp-backup-*/*`: the object-level actions (`s3:GetObject`, `s3:PutObject`, `s3:DeleteObject`, versions, tagging, retention, `s3:RestoreObject`, multipart).

Do not attach the large policy for the Console agent's AWS role (EC2, CloudFormation, IAM) to this user: its access keys are stored in the Console and on the ONTAP system. Customer-managed KMS keys would need KMS permissions and are untested.

**S3-compatible policies need `https://` in the server address (tested 2026-12-16):** the credential stores the server as a bare host name (`s3.rbx.io.cloud.ovh.net`), and the Console UI sends that bare name. On 2026-12-15/16 policy creation with the bare name failed with HTTP 500 ("Internal server error", problem type `protect.trident.netapp.io/problems/34", no detail) in the script for every policy type and in the Console UI ("The server was unable to process this request"). With `https://s3.rbx.io.cloud.ovh.net` the script created the policies, and a protected application completed its first backup. Sending `X-Agent-Id` and `x-netapp-workspace-id` headers like the UI made no difference. On 2026-11-18 the bare name had still worked, so the Console changed in between; the UI failure looks like a Console bug. The `s3-compatible-*.sh` scripts therefore add `https://` when the address has no scheme; an address that already has `http://` or `https://` is sent as given, and `S3COMPAT_ADD_SCHEME=false` sends it unchanged. The other targets are unchanged.
