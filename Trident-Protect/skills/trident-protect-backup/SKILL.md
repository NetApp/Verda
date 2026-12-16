---
name: trident-protect-backup
description: Protect Kubernetes applications with NetApp Trident Protect using the tridentctl-protect CLI - on-demand snapshots and backups (incremental or full, Kopia or Restic), protection schedules (hourly, daily, weekly, monthly, custom with retention and a full-backup rule), listing, pausing and deleting them, and checking results. Use this skill whenever the user wants to back up, snapshot, protect, schedule backups, set retention, take a full backup, pause or delete a schedule, delete old snapshots or backups, or mentions Snapshot CR, Backup CR, Schedule CR, tridentctl-protect create snapshot/backup/schedule, snapshot retention, backup retention, recurrence rule, even if they don't say "skill".
---

# Trident Protect: snapshots, backups and schedules

**Experimental, not yet tested on a live cluster.** Tell the user at the start and recommend a test application first.

Needs an AppVault and an Application (`trident-protect-setup`). Restores are `trident-protect-restore`; hooks that quiesce the application are `trident-protect-hooks`.

Read `references/conventions.md` first. Flags are in `references/cli-reference.md`, unverified paths in `references/tested-status.md`.

## Scripts (run from their `scripts/` folder)

| Script | Use |
| --- | --- |
| `00-prerequisites/scripts/check-env.sh` | environment and CLI check |
| `00-prerequisites/scripts/tp-run.sh [--yes] -- ...` | preview, then run a create or delete |
| `00-prerequisites/scripts/wait-for.sh` | wait for `Completed` |
| `04-schedules/scripts/set-schedule-enabled.sh` | pause or resume a schedule |
| `04-schedules/scripts/backup-chains.sh -n NS [--app A]` | which backups are full or incremental and which repository they share (the CLI didn't show it before ASTRACTL-36589 was fixed; use the CLI first on a release that does) |
| `06-execution-hooks/scripts/hook-results.sh` | what hooks did during a snapshot or backup |

## Workflow

1. **Look up**: `tridentctl-protect get appvault`, `get application -n NS`. Confirm the application and AppVault names and that the AppVault is `Available`. Name the kubectl context to the user.
2. **On-demand snapshot or backup**, always `-n APPNS` and an explicit name (for example `snap-shop-20261209-1741`):
   - snapshot: `tp-run.sh -- create snapshot NAME --app APP --appvault V -n APPNS`
   - backup: `... create backup NAME --app APP --appvault V -n APPNS` (add `--full-backup` for a non-incremental backup, `--snapshot SNAP` to back up an existing snapshot of the same application (add `--cleanup-snapshot=false` so the user's snapshot is kept: tested, it is kept; untested what the default does), `--data-mover Kopia|Restic`)
   Preview, yes, `--yes`, then `wait-for.sh --kind snapshot|backup --name NAME -n APPNS` (add `--timeout`; backups can take hours: a timeout is not a failure). Check `tridentctl-protect get backup NAME -n APPNS` and `hook-results.sh` if hooks exist (they fail softly).
3. **Schedule**: ask for the cadence, the retention of snapshots and backups, and whether backups or only snapshots. Then `create schedule NAME --app APP --appvault V -n APPNS --granularity ... --snapshot-retention N --backup-retention N` with the time fields for the granularity (Daily needs hour and minute, Weekly adds `--day-of-week`, Monthly `--day-of-month`, Custom `--recurrence-rule`); `--full-backup-rule Always|"Monday,Thursday"` for periodic full backups (Daily granularity only: an hourly schedule with a rule is rejected). Explain the trade-off: incremental-only chains restore slower and rely on one repository, a full backup starts a new repository (`references/cli-reference.md`, section Full and incremental backups). Check the result with `backup-chains.sh`; `--run-immediately` only if the user wants a run now. Tell the user the cluster's schedule time zone is not confirmed (assume UTC). Both retentions 0 makes a schedule that does nothing: don't create it.
4. **Manage**: `tridentctl-protect get schedule|snapshot|backup -n APPNS`; pause with `set-schedule-enabled.sh --name N -n APPNS --enabled false`; delete with `tp-run.sh -- delete snapshot|backup|schedule NAME -n APPNS` (preview, yes, `--yes`). With reclaim policy Retain the bucket data stays: say so. Deleting a schedule's effect on objects it created is undocumented: say so.

## Console-connected clusters
If the cluster is managed by NetApp Backup and Recovery, backups must use `--data-mover CBS` and Kopia|Restic are rejected by the webhook; protection policies come from the Console and are assigned by annotation (see references/cli-reference.md); check `kubectl get deploy -n trident-protect` for `trident-protect-connector`. A CBS failure (`CBSRelationship ... could not be established`) is diagnosed in the Console job monitor and ONTAP EMS, not in the CLI. Never ask the user to disconnect the cluster from the Console without them deciding it; it changes their existing protection.
Seen live on 26.11.0-console: the policy's Schedules have `granularity: Custom` with a `recurrenceRule` (no hour/minute fields), data mover CBS; Console schedules also create a ReplicateSnapshot per snapshot (`kubectl get replicatesnapshots.protect.trident.netapp.io -n NS`; restore with `create replicatesnapshotrestore`, see `trident-protect-restore`). Don't change or delete Console's objects. `backup-chains.sh` reports CBS backups as "CBS (no chain info)". `tridentctl-protect get exechook -A` only looked in `trident-protect`: use `kubectl get exechooks.protect.trident.netapp.io -A`.

## Guardrails

- Never delete repository folders or other objects in the bucket by hand: backups of a chain need their repository, restores fail without it. Older releases left a Kopia repository behind after deleting a backup with reclaim policy `Delete` (ASTRACTL-34549, now fixed): if one is found, say so, don't clean it up unasked.
- Snapshots are not backups: they sit on the same storage. For disaster recovery use backups, and a different AppVault location than the data's cluster.
- Never delete snapshots or backups the user didn't name; never use `delete ... --all` or `--remove-finalizers` unless the user asks.
- Report the state you saw (`Completed`, `Failed`, running) and what you didn't verify.
