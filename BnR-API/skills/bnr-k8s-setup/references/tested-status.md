# What has been tested

Status as of 2026-12-30, from live tests against a NetApp Console account with an OpenShift cluster (`pu-ocp1`), Trident Protect `100.2610.1-console` and `100.2611.0-console`, an ONTAP S3 server, an Azure storage account and an AWS account. "Live" means run against the real Console API. The section READMEs hold the details and dates.

Update this file (in `skills/_shared/`, then run `skills/sync.sh`) when a test result changes.

## Setup (skill `bnr-k8s-setup`)

| Area | Status |
| --- | --- |
| Refresh token to access token, `bnr_renew_token` | Live (again 2026-12-18 after the NetApp Console local changes; NetApp Console local sign-in with `NCL_USERNAME` and `NCL_PASSWORD` live 2026-12-18: token returned; a wrong password stops with the server's reason, for example `Invalid user credentials`) |
| Account discovery (`discover.sh`) | Live. Agent names (`list-connectors`): live 2026-12-03. Accounts with non-UUID IDs (`account-xxxx`) untested for Backup and Recovery |
| Credential: ONTAP S3 | Live (`create-s3-credential.sh`, returns a job ID) |
| Credential: Azure | Live (2026-11-11) |
| Credential: AWS | Live (2026-11-17, HTTP 200, no job ID). `--wait` not run. The IAM user needs more than the basic backup permissions: see "AWS IAM permissions" in `06-protection-policies/README.md` |
| Credential: S3-compatible | Live (2026-10-28; again 2026-12-03 with `--wait`; 2026-12-18, HTTP 201 with a job ID, then listed). One credential per backup target endpoint: delete an existing one for the same endpoint in the Console first |
| Credential: StorageGRID | Untested |
| Deleting credentials | No API example; use the Console UI |
| Add ONTAP cluster to canvas | `--dry-run` only (2026-11-13); live add not repeated |
| Bucket: ONTAP S3 | Live (2026-11-13). The call creates the bucket on the ONTAP S3 server |
| Bucket: AWS S3 | Live (2026-11-17 and 2026-11-18 with the `netapp-backup-` prefix; 2026-12-07 in `us-east-1` and 2026-12-09 in `eu-central-1`, both with `--wait`); tags tested 2026-10-30. `--list-regions` needs `ec2:DescribeRegions` on the IAM user |
| Storage account: Azure | Live (2026-10-28, not retested) |
| Bucket: S3-compatible | Live (2026-10-28; again 2026-12-03 with `--wait`; 2026-12-18 with `--wait`, OVH Object Storage) |
| `CURL_OPTS`, stop on non-JSON responses and `AGENT_ID` lookup in sections 01-05 and 07 | Stub-tested 2026-12-17. SaaS live 2026-12-18 (Console release of 17 December 2026): `bnr_renew_token`, `discover.sh`, `list-clusters.sh`, `list-buckets.sh`, `list-k8s-apps.sh`, `create-s3-credential.sh`, `create-s3-compatible-bucket.sh`, `create-app-API.sh`. NetApp Console local live 2026-12-18 (`CURL_OPTS="-k"`, `AGENT_ID` unset and read from `/system/about`): `list-clusters.sh`, `list-k8s-apps.sh`, `list-k8s-policies.sh` and `list-buckets.sh` (ONTAP S3 and StorageGRID credentials and buckets listed). `list-buckets.sh --provider AWS` without `--aws-account-id` gets a non-JSON answer on NetApp Console local, so the AWS account lookup is probably not available there. Credential and bucket creation on NetApp Console local: live 2026-12-18 (S3-compatible). `discover.sh` does not work there: `/tenancy/account` returns the web app's HTML page, so set `ACCOUNT_ID` yourself. `create-occm-credential.sh --dry-run` and `create-app-API.sh --dry-run` (cluster lookup) work; creating an application on NetApp Console local is untested (the only cluster there was `removed`) |
| Bucket: StorageGRID | Untested |
| Object lock (any provider), customer-managed KMS keys | Untested |
| OCCM credential, Trident Protect install, cluster `connected` | Live (2026-11-16 with chart `100.2610.1-console`, 2026-12-02 with `100.2611.0-console`). Install can fail on a leftover webhook configuration (see section 05 README) |

## Policies (skill `bnr-k8s-policies`)

| Area | Status |
| --- | --- |
| ONTAP S3: local-snapshot, disk-to-object, disk-to-disk, 3-2-1-fanout | Live (2026-11-16) |
| AWS: all four types | Live (2026-11-17). Secondary-system types were created while the secondary ONTAP was unreachable: creation does not check reachability |
| Azure: all four types | Live (2026-10-29), not retested with Trident Protect 100.2610.1 |
| StorageGRID: all four types | SaaS: untested. NetApp Console local 5.1.0 (2026-12-17): live, all four types, with the credential and bucket lookups |
| S3-compatible: 3-2-1-fanout | Live (2026-11-18, OVH bucket): policy created, app protected, first backup, replication and object copy completed. Again 2026-12-18 (Console release of 17 December 2026): credential, bucket, policy with `--secondary-target`, and app created with the scripts; the app became `protected` and `Healthy` and the backup data (AppVault files and the application folder) appeared in the bucket |
| S3-compatible: local-snapshot, disk-to-object, disk-to-disk | Dry-run only (same provider block as the fan-out) |
| S3-compatible: server address in policies | Needs `https://<host>`: with the bare host name the script and the Console UI both returned HTTP 500 on 2026-12-16; with `https://` the script worked (policy and first backup). The scripts add `https://` (see section 06 README) |
| S3-compatible on NetApp Console local: local-snapshot, disk-to-object, disk-to-disk, 3-2-1-fanout | Live (2026-12-18): credential and bucket created with `create-s3-credential.sh` and `create-s3-compatible-bucket.sh` (both with `--wait`), all four policy types created with `--secondary-target`, listed and deleted (HTTP 204). `AGENT_ID` unset, `CURL_OPTS="-k"`. No application was protected, so no backup ran |
| `--secondary-target`, `--list-secondary-targets` | Live (2026-12-03, S3-compatible 3-2-1-fanout, `rtp-a800-c01 \| patricu \| rtp_a800_02_NVME_SSD`) |
| Weekly and monthly schedules | Live (2026-12-17, ONTAP S3 3-2-1-fanout, `--weekly --monthly`) |
| `--partial-backup true`, `--retry-count`, `--retry-after`, `--hourly-retention`, `--daily-retention`, `--object-hourly-retention`, `--object-daily-retention` | Live (2026-12-18, S3-compatible disk-to-object): the Console stored and returned `partialBackup.enabled: true`, the retry settings and the retention counts. Only the policy was created; a backup with partial backup enabled was not run. `--secondary-*-retention` and `--replica-*-retention`: untested |
| Listing policies (`list-k8s-policies.sh`) | Live (2026-12-07 and 2026-12-08), including the object target and secondary system columns |
| AWS disk-to-object, chart `100.2611.0-console` | Live (2026-12-09): bucket created with `create-aws-s3-bucket.sh` in `eu-central-1`, policy and app created through the skills, `Protected` after about 4 minutes, scheduled hourly incremental completed; repeated with a bucket created in the AWS console, the service created the ONTAP cloud target itself. Earlier failure 2026-12-03/04 (AppVault with the global S3 endpoint, no backup started) was caused by missing IAM permissions, not by the region or the script payload. Related ticket ASTRACTL-38714 (the UI lists no AWS backup targets for policies) was not rechecked. See "AWS IAM permissions" in `06-protection-policies/README.md` |
| Deleting a policy that no application uses (`delete-k8s-policy.sh`) | Live (2026-11-17, HTTP 204; again 2026-12-17 on SaaS and NetApp Console local) |
| Deleting a policy that is still assigned to an application | Untested; delete or unprotect the applications first |
| NetApp Console local 5.1.0 (build 8561): ONTAP S3 and StorageGRID, all four types, create, list, delete | Live (2026-12-17) with a user token (a service-account token was refused on the lookup routes). `CONSOLE_API` is the host root; `AGENT_ID` is read from `GET /system/about` when unset; `CURL_OPTS` for the certificate. Azure, AWS and S3-compatible untested on NetApp Console local |
| HTML instead of JSON (wrong `CONSOLE_API`) | Scripts stop with a hint (stub, 2026-12-17). SaaS live 2026-12-18 with `CONSOLE_API` set to the web app path: the server answers with a 404 page, all three scripts tried exited with 1 and no raw HTML parse errors; the hint for a non-JSON error body was added after that run and is stub-tested only |

## Applications (skill `bnr-k8s-protect`)

| Area | Status |
| --- | --- |
| Skills against NetApp Console local, no cluster (interactive Claude Code session) | Live (2026-12-30): `bnr-k8s-setup`, `bnr-k8s-policies` and `bnr-k8s-protect` listed clusters and policies, took the agent ID from `/system/about` and did not rely on `discover.sh`. S3-compatible credential and bucket created (dry-run first, approval, `--wait`), then local-snapshot and 3-2-1-fanout policies created and listed. Protecting an application stopped at the dry-run because the only cluster was `removed`. A local-snapshot policy created with `s3-compatible-1-local-snapshot.sh` stores an object store reference too; whether the API requires it is untested. Wrong `CONSOLE_API` through the skills: not run |
| Create and protect in one run (`create-app-API.sh`) | Live (S3-compatible 3-2-1 fan-out again 2026-12-18, app `protecting` right after the call and `protected` / `Healthy` later; Azure and AWS policies, 2026-11-16 and 2026-11-17; S3-compatible 3-2-1 fan-out, 2026-11-18 and 2026-12-02 through the skills; AWS disk-to-object, 2026-12-09) |
| Create without a policy, protect later by POST `/protect` | Live (2026-11-16) |
| Annotations `protection-command` (`protect`, `unprotect`) and `protection-policy-name` on an API-created app | Live (2026-11-16; `unprotect` on a `Protected` app again 2026-12-04). On an application in state `Failed` the `unprotect` annotation is ignored (observed 2026-12-08) |
| Application whose first backup failed | Observed 2026-12-08: the cloud relationship stays stuck on the failed job and the controller retries hourly (up to 5 times); a new `/protect` call reuses it and fails at once. Delete the application in the Console and its AppVault on the cluster, then create and protect it again |
| Create app with the Trident protect CLI and annotations | Tested in a NetApp Community post (March 2026) |
| List applications (`list-k8s-apps.sh`) | Live (2026-12-18): shows the state, protection state, health and policy name; the policy column is `-` while the application is still `protecting` |
| Verify first backup via CR annotations (`Protected`, `Failed`) | Live (2026-11-17) |
| On-demand backup with `tridentctl-protect create backup ... --data-mover CBS` | Live (2026-11-17) |
| Unprotect and delete an application in the Console | Observed (2026-11-17): delete is disabled while protected; deleting removes snapshots, backups and bucket objects |
| Stale AppVault after deleting and recreating a target | Observed 2026-12-16: first backup blocked until the AppVault was reconciled with an annotation (see section 07 README) |
| Several applications on one namespace | Accepted |
| ONTAP cloud targets after deleting applications | Observed 2026-12-09: the targets the service had created for AWS buckets disappeared from the ONTAP system after the applications and AppVaults were deleted; the cause was not isolated |
| Label selectors, VM apps (`virtual-machine-label-selector`), `--site-prefix` / `--policy-file` | Untested |
| Restore operations | Untested; not covered by these skills |
| Deleting an application through the API | No example; use the Console |
