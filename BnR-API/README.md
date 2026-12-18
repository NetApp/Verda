# Automating NetApp Backup and Recovery with the API

Community examples for automating NetApp Backup and Recovery operations through the NetApp Console API with `curl` and `jq`.

> **Support:** These examples are provided as-is under **Community Support** and are not officially supported by NetApp. The NetApp Console API can change. Always check the [official API documentation](https://docs.netapp.com/us-en/console-automation/) and test in a non-production environment first.

> **Experimental AI skills:** [`skills/`](skills/README.md) packages these scripts as three Claude skills (`bnr-k8s-setup`, `bnr-k8s-policies`, `bnr-k8s-protect`). The skills are **experimental**: they run scripts that create and delete real cloud resources, so use a test account or non-production resources first. The scripts and READMEs in the numbered sections remain the source of truth; the skills contain generated copies.

> **NetApp Console local:** Only the protection policy scripts (section 06: create, list and delete with ONTAP S3 and StorageGRID) have been tested with NetApp Console local 5.1.0 (see the NCL section of its README). The other scripts (sections 00-05 and 07) now honor `CURL_OPTS`, look up `AGENT_ID` and stop on non-JSON responses, and section 00 has an NCL sign-in. The sign-in and the read-only calls of sections 01, 04, 05 and 07 were tested live on NetApp Console local on 2026-12-18; credential and bucket creation (S3-compatible) and the S3-compatible policies were tested there on 2026-12-18. `discover.sh` does not work on NetApp Console local (no `/tenancy` routes). Creating applications and the skills have **not been tested with NetApp Console local** yet. Using them there might require changes, for example to the API endpoint, the authentication flow or the available API calls.

## Prerequisites

- A NetApp Console account with a deployed Console agent
- `bash`, `curl` and [`jq`](https://jqlang.github.io/jq/)
- For cluster onboarding: `kubectl` and `helm`

## How to use this folder

Work through the sections in order the first time. Later sections assume the environment variables set up in the earlier ones.

| Section | What it covers |
| ------- | -------------- |
| [00-authentication](00-authentication/README.md) | Refresh token → access token, environment variable summary |
| [01-account-discovery](01-account-discovery/README.md) | Find account (organization) ID, workspace/project ID, agent ID; check agent association; a [script](01-account-discovery/scripts/discover.sh) lists them and prints `export` lines |
| [02-credentials-and-targets](02-credentials-and-targets/README.md) | Add cloud and object storage credentials: [Azure](02-credentials-and-targets/azure.md), [AWS S3](02-credentials-and-targets/aws-s3.md), [ONTAP S3](02-credentials-and-targets/ontap-s3.md), [StorageGRID](02-credentials-and-targets/storagegrid.md) (untested), [S3-compatible](02-credentials-and-targets/s3-compatible.md). A [script](02-credentials-and-targets/scripts/create-s3-credential.sh) covers ONTAP S3, StorageGRID and S3-compatible; two more scripts cover [Azure](02-credentials-and-targets/scripts/create-azure-credential.sh) and [AWS](02-credentials-and-targets/scripts/create-aws-credential.sh) (AWS untested) |
| [03-add-ontap-to-canvas](03-add-ontap-to-canvas/README.md) | Add an on-premises ONTAP cluster to the canvas (needed as secondary target for disk-to-disk and 3-2-1 policies) |
| [04-create-backup-target](04-create-backup-target/README.md) | Create an object-storage bucket as a backup target (ONTAP S3, AWS, Azure, StorageGRID, S3-compatible; needed before disk-to-object and 3-2-1 policies) and list the existing buckets |
| [05-cluster-onboarding](05-cluster-onboarding/README.md) | Create an OCCM credential, install Trident Protect, list discovered Kubernetes clusters |
| [06-protection-policies](06-protection-policies/README.md) | Create, list and delete protection policies (local snapshot, disk-to-object, disk-to-disk, 3-2-1 fan-out) for Azure, AWS S3, ONTAP S3, S3-compatible and StorageGRID (untested) targets |
| [07-create-app](07-create-app/README.md) | Create a Kubernetes application and assign a protection policy to it (optional), verify the first backup |
| [skills](skills/README.md) | **Experimental.** Claude skills built from the sections above (`bnr-k8s-setup`, `bnr-k8s-policies`, `bnr-k8s-protect`), with a `sync.sh` that copies the scripts into them |
| [lib](lib/bnr-common.sh) | Shared shell helpers used by the scripts |

## Conventions

- Every example uses environment variables (`CONSOLE_API`, `ACCOUNT_ID`, `AGENT_ID`, `ACCESS_TOKEN`, ...). Nothing is hard-coded.
- All IDs, hostnames, keys and secrets are **placeholders**. Never commit real values.
- Each topic follows the same structure: purpose, required variables, command, verification. Example output is intentionally not included; it differs per environment.
- Copy `00-authentication/env.sh.example` to `env.sh`, fill it in, and `source` it. `env.sh` is git-ignored.
- Each section keeps its scripts in a `scripts/` subfolder. Scripts that create or delete something take `--dry-run` to preview the request first.
- Treat refresh tokens, access tokens, client secrets and cloud keys like passwords.
- `CURL_OPTS` adds options to every curl call of the scripts, for example `CURL_OPTS="--cacert <ca.pem>"` for the internal certificate of a NetApp Console local deployment (`-k` only for tests). On NetApp Console local, `CONSOLE_API` is the host root (`https://<host>`) and `AGENT_ID` can stay unset: the scripts read it from `/system/about`. A response that is not JSON (usually a wrong `CONSOLE_API`) stops the script with a hint.

## Contributing

See the [Contribution Guide](../README.md#contribution-guide) in the main README. For API examples, please also:

1. Follow the topic structure above and use placeholders only.
2. Note the date and Console/Trident Protect version you tested with.
3. Mark untested commands clearly with "Untested" in the title.
4. Run `shellcheck` on any `.sh` file.
5. After changing scripts or READMEs that the skills use, run `skills/sync.sh` so the skill copies stay current, and update `skills/_shared/tested-status.md` when test results change.
