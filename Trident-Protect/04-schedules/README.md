# 04 Schedules

A schedule creates snapshots and/or backups on a cadence and removes old ones by retention. Create it in the application's namespace.

```bash
# daily at 02:30, keep 7 snapshots and 14 backups, full backup on Sundays
./tp-run.sh -- create schedule daily-shop --app shop --appvault my-vault -n shop \
  --granularity Daily --hour 2 --minute 30 --snapshot-retention 7 --backup-retention 14 --full-backup-rule Sunday
```

| Granularity | Required fields |
| --- | --- |
| Hourly | `--minute` |
| Daily | `--hour --minute` (weekday `--full-backup-rule` only here) |
| Weekly | `--day-of-week 0-7 --hour --minute` |
| Monthly | `--day-of-month 1-31 --hour --minute` |
| Custom | `--recurrence-rule "<RFC 5545 rule>"` |

Retention `0` = none of that kind: `--backup-retention 0` makes a snapshot-only schedule. Both zero does nothing. Other flags: `--full-backup-rule Always`, `--data-mover`, `--run-immediately`, `--enabled=false`, `--snapshot-reclaim-policy`, `--backup-reclaim-policy`. Schedule times are **UTC** (confirmed live). Scheduled objects are named `<granularity>-<hash>-<UTC timestamp>` (`daily-...`, `custom-...`); the hash identifies the schedule, and the label `created-by-trident-protect-schedule-uid` links an object to its Schedule UID. Retention also prunes `Retain` backups (CR and bucket entry); on-demand backups are never pruned.

## Full and incremental backups

All backups are incremental by default: the first backup of an application creates a repository (Kopia or Restic) in the bucket, later ones add to it. A **full backup** (`create backup --full-backup`, or a schedule's `--full-backup-rule`) starts a **new repository** (path `kopia_YYYYMMDD_HHMMSS` or `restic_...`), so later incremental backups depend on that repository, not on older ones. A long incremental-only chain restores slower, has more fragmented data and a bigger blast radius if one repository is damaged: a periodic full backup limits that.

- Schedule: `--full-backup-rule "Monday,Wednesday,Friday,Sunday"` (Daily granularity, weekday names) or `Always`. The webhook rejects other forms, for example `--granularity Hourly ... --full-backup-rule 17`: `invalid value 17 in annotation protect.trident.netapp.io/full-backup-rule`. The rule is the annotation `protect.trident.netapp.io/full-backup-rule` on the Schedule.
- A backup made as a full backup carries `protect.trident.netapp.io/full-backup: "true"`; the very first backup of a repository (also a full one) has no annotation. `tridentctl-protect get backup` shows neither: use `04-schedules/scripts/backup-chains.sh -n NS [--app A]` (TYPE and REPOSITORY columns).
- Each volume has its own repository (`.status.progress.volumeBackups[].repositoryPath`): an application with two PVs has two.
- **Never delete repository folders in the bucket by hand.** Every backup of a chain needs its repository: in the test, after a repository was removed manually, restoring an incremental backup of it failed ("kopiaVolumeRestore failed ... permanent error", `RollingBack`, then `Failed`).
- Deleting a backup with reclaim policy `Delete` left its Kopia repository in the bucket on older releases (ASTRACTL-34549, now fixed); on an older release check the bucket for orphaned repositories. Restic restores of other backups kept working after deleting incrementals.
- The CLI has no `--full-backup-rule` listing, and generated schedule names differ between `--dry-run` and the real run (`web-2544bm` versus `web-qfr01u`): always pass an explicit name.

An in-place restore pauses all schedules of the application itself (`spec.enabled=false`) and enables again, about a minute later, those that were enabled before (a schedule you paused by hand stays paused); a fire inside that window is skipped. After the restore the PVC is new, so the next backup starts a new chain.

Pause or resume: `scripts/set-schedule-enabled.sh --name daily-shop -n shop --enabled false`. List: `tridentctl-protect get schedule -n shop`. Delete: `tp-run.sh -- delete schedule NAME -n shop` (what happens to the objects it created is undocumented).
