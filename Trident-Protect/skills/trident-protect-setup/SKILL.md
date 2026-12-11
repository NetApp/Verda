---
name: trident-protect-setup
description: Prepare NetApp Trident Protect on a Kubernetes or OpenShift cluster with the tridentctl-protect CLI - check the environment and CLI version, create the Secret and AppVault (AWS S3, Azure Blob, Google Cloud, generic S3, ONTAP S3, StorageGRID) and define Applications (one namespace, several namespaces, label selectors, cluster-scoped resources, resource filters). Use this skill whenever the user wants to set up Trident Protect, create an AppVault or bucket definition, register or define an application for protection, protect a multi-namespace or label-selected app, or mentions AppVault, Application CR, namespaces with labels, resource filter, appvaultcontent, tridentctl-protect create appvault/application, even if they don't say "skill".
---

# Trident Protect: AppVaults and applications

**Experimental, not yet tested on a live cluster.** Tell the user at the start and recommend a test namespace and bucket first.

Uses the `tridentctl-protect` CLI (latest release, installed on the user's machine) with a few helper scripts. Snapshots, backups and schedules are `trident-protect-backup`, restores `trident-protect-restore`, execution hooks `trident-protect-hooks`.

Read `references/conventions.md` first (secrets, namespaces, the look up, preview, confirm, run, verify protocol). `references/cli-reference.md` has every flag; `references/tested-status.md` says what is unverified: say so when the user depends on such a path.

## Scripts (run from their `scripts/` folder; all have `--help`)

| Script | Use |
| --- | --- |
| `00-prerequisites/scripts/check-env.sh [--latest]` | tools, CLI version, CRDs, controller, AppVaults, StorageClasses |
| `00-prerequisites/scripts/install-protect.sh --cluster-name N [--version V]` | preview, then (with `--yes`) install or upgrade standalone Trident Protect with Helm |
| `00-prerequisites/scripts/tp-run.sh [--yes] -- create ...` | preview, then (with `--yes`) run a `tridentctl-protect` create or delete |
| `00-prerequisites/scripts/wait-for.sh --kind K --name N -n NS` | wait for `Available` / `Completed` |
| `01-appvaults/scripts/create-appvault-secret.sh` | create the credentials Secret from environment variables |

YAML fallbacks for what the CLI can't express: `02-applications/templates/`.

## Workflow

1. **Environment.** Name the kubectl context to the user, run `check-env.sh --latest`. It must show the CLI, the CRDs, the controller, a StorageClass and a VolumeSnapshotClass. If the CLI is missing or old, give the download link and stop. If Trident Protect isn't installed, offer `install-protect.sh --cluster-name NAME --context CTX` (needs helm): show the plan and the `helm --dry-run` output, ask the user, then run it with `--yes` and re-run `check-env.sh`. Never use it on a Console-managed cluster (the script refuses it); uninstalling is never done without the user explicitly asking, see 00-prerequisites/README.md.
2. **Secret.** Ask for the provider and bucket (the bucket must exist). The user exports the credentials in their own shell (`S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY`, or for S3 an AWS profile with `create-appvault-secret.sh --aws-profile NAME`; Azure `AZURE_ACCOUNT_NAME` and `AZURE_ACCOUNT_KEY`; `GCP_CREDENTIALS_FILE`), never in the chat. `create-appvault-secret.sh --name NAME --kind s3|azure|gcp --dry-run`, then without `--dry-run` after the user's yes. Skip this for `--iam` (AWS) or an existing Secret. Optional vault password: `--vault-password-secret NAME` (`VAULT_PASSWORD`); tell the user to keep it, backups can't be restored without it after the cluster is lost.
3. **AppVault.** `tp-run.sh -- create appvault <Provider> <name> --bucket B --endpoint HOST --secret NAME` (endpoint is the host only, no `https://`) (flags per provider in the reference; GCP: `--project ID --secret NAME/credentials`). Show the preview, get a yes, re-run with `--yes`, then `wait-for.sh --kind appvault --name NAME` and `tridentctl-protect get appvault`.
4. **Application.** Ask what belongs to it, check what exists (`tridentctl-protect get application -A`) to avoid overlaps, then map:
   - whole namespace: `create application NAME -n NS --namespaces NS`
   - several namespaces: `--namespaces "ns1,ns2"` (the CR namespace `-n` is one of them)
   - a labelled part of a namespace: `--namespaces "ns1(app=db)"` (two applications in one namespace is fine with different labels)
   - cluster-scoped resources: `--csr "group/version/Kind,..."` (all objects of the kinds; e.g. `storage.k8s.io/v1/StorageClass`), or `templates/cluster-scoped.yaml` to select by label
   - include or exclude kinds, names, labels: `--resource-filter-include` / `--resource-filter-exclude` with the JSON shown in the reference; `matchExpressions` need the YAML template.
   - **selective backup** (backups have no filters, the application is the filter): a labelled part, without volumes, only volumes (PVC-only), everything except label `backup=no`: recipes in `02-applications/README.md`. Excluding by label with an Exclude filter is broken in 25.06 (ASTRACTL-36521), use the `matchExpressions` template; PVC-only needs PV and VolumeSnapshotClass too before 26.10. After creating one, test it: back up and restore into a scratch namespace, and look at what arrived.
   Preview, yes, `--yes`, verify with `get application`.
5. **Next**: tell the user the application is defined but not protected yet: snapshots, backups and schedules are `trident-protect-backup`.

## KubeVirt VMs
Protect VMs with `create application --virtual-machines "ns(vm1,vm2)"` (named VMs) or `--namespaces "ns(label=value)"` (dynamic, label only the VM CR). Pick one mode. Details in references/cli-reference.md.

## Guardrails

- Never ask for or print keys, passwords or service account JSON. Check only that variables are set (`[ -n "$VAR" ] && echo set`).
- Creating an AppVault does not create the bucket. Deleting an AppVault or Application needs the user's explicit yes, a look at what still references it (`get all`, `get backup,snapshot,schedule -A`), and never `--remove-finalizers`.
- `--prefix` on the AppVault: backup deletions failed with a prefix on older releases (ASTRACTL-34164, now fixed). Only add a prefix when the user needs one, and verify a backup deletion on their release.
- `--skip-cert-validation` and `--no-tls` are lab options: say that production should use a trusted certificate.
- Report what verification showed (state, message) and what wasn't verified.
