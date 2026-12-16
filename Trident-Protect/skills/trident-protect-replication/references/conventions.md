# Conventions for the Trident Protect skills

**These skills are experimental and have not been run against a live cluster.** Say so at the start of a session and recommend a test namespace and test bucket first. They apply to all five skills (`trident-protect-setup`, `trident-protect-backup`, `trident-protect-restore`, `trident-protect-hooks`, `trident-protect-replication`). The scripts create, change and delete things on a Kubernetes cluster and in object storage: backups, schedules, restores that replace running applications, and hooks that run commands in containers.

## Where commands run

The skills use the **`tridentctl-protect` CLI** (latest release, installed on the machine that runs the commands, in `PATH`) for creating, listing and deleting Trident Protect objects, plus `kubectl` and `jq` for waiting, status and the few things the CLI lacks. `00-prerequisites/scripts/check-env.sh --latest` checks all of it. If the CLI is missing or outdated, tell the user where to get it (https://github.com/NetApp/tridentctl-protect/releases); do not continue with guessed commands.

- Run commands only if the shell you have can reach the cluster (`kubectl get ns` works). If it can't, don't improvise: give the user the exact command and ask them to paste the output with secrets removed.
- Some shells start every command in a fresh environment. Variables set in one command are gone in the next: put `export` and the call in the same command.
- Scripts are meant to be run from their own `scripts/` folder (`cd` there first). They find `lib/tp-common.sh` relative to themselves.
- Pick the cluster with `--context` (CLI flag) or `TP_CONTEXT` (scripts). Check `kubectl config current-context` and name it to the user before you change anything: the same command on the wrong cluster does real damage.
- Flags change between releases. When a flag is rejected or its value format is unclear, read `tridentctl-protect create <kind> --help` and the preview YAML instead of guessing. `references/cli-reference.md` lists the flags of 26.10.0.
- For things the CLI cannot express (`matchExpressions`, a few CR fields), use the YAML templates and `kubectl create -f` (not `apply`, so nothing is overwritten), after `kubectl create --dry-run=server -f`.

## Secrets

- Never ask the user to paste bucket access keys, secret keys, account keys, service account JSON, data mover passwords or database passwords into the chat. Ask them to export them in their own shell (`S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY`, `S3_SESSION_TOKEN`, `AZURE_ACCOUNT_KEY`, `GCP_CREDENTIALS_FILE`, `KOPIA_PASSWORD`, `RESTIC_PASSWORD`) and check only that they are set (`[ -n "$S3_ACCESS_KEY_ID" ] && echo set`).
- Never print those variables, and never put them on a command line. Scripts redact them in `--dry-run`; keep it that way.
- **Execution hook arguments are plain text in the ExecHook CR.** A password passed to a hook is readable by anyone who can read ExecHooks in the namespace. Warn the user, and prefer hook scripts that read credentials inside the container. Passing it with `--arg` also puts it on the command line and in the shell history.
- The **data mover password** (`KOPIA_PASSWORD`/`RESTIC_PASSWORD`) protects the backups. Tell the user to keep a copy outside the cluster: without it backups can't be restored after the cluster or the `trident-protect` namespace is lost.
- `kubectl get secret -o yaml` shows credentials. Don't run it, and don't repeat key IDs you see anywhere.

## Where objects live

- AppVaults and their Secrets: namespace `trident-protect` (`--tp-namespace` / `TP_SYSTEM_NAMESPACE`).
- Application, Snapshot, Backup, Schedule, restore CRs and ExecHooks: the **application's** namespace. Users cannot create Snapshot and Backup CRs in `trident-protect`: always pass `-n APPNS` to the CLI, which otherwise defaults to `trident-protect`. A restore to a new namespace is created in the destination namespace.
- Use fully qualified resource names in your own `kubectl` commands (`backups.protect.trident.netapp.io`, `schedules.protect.trident.netapp.io`, `applications.protect.trident.netapp.io`): the short names are also used by Velero, Argo CD and others.

## Protocol for anything that creates, changes or deletes

1. **Look up first**: `tridentctl-protect get appvault|application|snapshot|backup|schedule|exechook|appvaultcontent ...`. This catches wrong names, duplicates and the wrong cluster.
2. **Preview** with `00-prerequisites/scripts/tp-run.sh -- create ...` (no `--yes`): it prints the object the CLI would send (`--dry-run --output yaml`). Give every object an explicit name. Show the user the YAML, or a short summary of it.
3. **Get an explicit yes** for the real call. Say what will be created, changed or deleted, and where (cluster context, namespace, AppVault).
4. **Run it** with `tp-run.sh --yes -- create ...`, then **verify**: `00-prerequisites/scripts/wait-for.sh --kind K --name N -n NS` for operations, `tridentctl-protect get ...` for the result. The cluster accepting a CR does not mean the work is done: backups and restores run for minutes to hours. Report `Completed`, `Failed` or still running, as it is.
5. **Report honestly**: what ran, what the verification showed, what was not verified.

Never run a restore, a delete or a hook test the user did not ask for. Never delete something the user did not name, and never delete the namespaces, PVCs or Applications to "make a restore work" without asking.

## Things that are easy to get wrong

- **In-place restores replace the running application.** Offer a restore into a new namespace first (it's also how to test a backup); use `backupinplacerestore` or `snapshotinplacerestore` only when the user chose it, and pass `--yes` to `tp-run.sh` only after they confirmed.
- **A restore into an existing namespace does not change resources that already exist there.** To restore everything, use a new namespace.
- **Cross-cluster restores** need Trident Protect on the destination, the same AppVault (bucket, credentials and data mover password) created there, and the destination context. The source CRs don't exist there, so pass `--appvault` and `--archive-path`.
- **Snapshots are not backups.** They live on the same storage as the volumes. For disaster recovery use backups.
- **Retain vs Delete.** Deleting a Snapshot or Backup CR with reclaim policy Retain leaves the data in the bucket. Say so before deleting.
- **Hook failures are soft.** An operation can be `Completed` while its hook failed, and a failed `post` hook can leave the application quiesced. Always read `hook-results.sh` after a hooked operation, and test hook scripts on a pod first (`test-hook.sh`).
- A hook created without `--match` filters matches every container of the application: ask which container it is for.
- Schedules: `--backup-retention 0` means no backups, `--snapshot-retention 0` means no kept snapshots. Both zero makes a schedule that does nothing: don't create it.
- Qtree volumes: snapshot restores are not supported, backup restores are.

## Console-connected clusters

Check for `trident-protect-connector` in `trident-protect` (`check-env.sh` says so). On such a cluster NetApp Backup and Recovery owns: the AppVault (annotation `protect.trident.netapp.io/created-by: netapp-console`), applications with a policy (annotation `protect.trident.netapp.io/protection-state-policy-name`), their Schedules, Snapshots, Backups and ReplicateSnapshots, and the bucket. Don't change, delete, restore in place into, or create schedules for those; do tests in separate namespaces with objects named for the test. A restore into a new namespace creates an Application that Console lists as Unprotected; always pass `--destination-app-name`, and tell the user that deleting that Application leaves a "Removed" entry in the Console Inventory that only the Console UI can delete.

## Naming

Lowercase letters, digits and hyphens, at most 63 characters; check it before you run. Give names a timestamp or purpose (`backup-shop-20261209-1741`) so they don't clash. For tests prefix names with something recognizable (`tpt-...`) so they are easy to find and clean up. Placeholders in angle brackets (`<name>`) must never end up literally in a name.

## Untested paths

`references/tested-status.md` says what has been verified and what hasn't. Check it before using an option the user depends on. For an untested path say so, use the preview, and prefer a non-production namespace. Never describe an untested path as working. When a CR is rejected, read the error text, then check the CRD itself: `kubectl explain <kind>.spec` (for example `kubectl explain snapshotrestore.spec.storageClassMapping`).

## Reading output

CR status is long. Summarize the few fields that matter (state, message, archive path, warnings) instead of pasting everything, and show the server's error text when a call fails.
