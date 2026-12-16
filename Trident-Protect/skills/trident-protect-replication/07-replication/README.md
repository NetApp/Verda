# 07 - Replication with SnapMirror (AppMirrorRelationship)

Replicate an application from a **source** cluster to a **destination** cluster with NetApp SnapMirror, fail over, resync and fail back. Source: [NetApp docs, Use SnapMirror replication](https://docs.netapp.com/us-en/trident/trident-protect/trident-protect-use-snapmirror-replication.html).

> **Experimental. The scripts here were only tested against stub `kubectl` and `tridentctl-protect` programs, never on a live cluster or with ONTAP** (see `skills/_shared/tested-status.md`). The CLI covers most of it: `create amr`, `patch amr --desired-state promoted|established [--promoted-snapshot S]`, `get amr`, `delete amr` and `create shutdownsnapshot`, and the `amr-*.sh` scripts wrap them with checks and previews. kubectl is used for what the CLI does not do (reading status, the allow-older-snapshots annotation on an existing AMR, clearing a leftover `promotedSnapshot`, `get tamu`). Use a test application first. Replication is asynchronous: a failover loses what was not transferred yet.

Every script is **single-cluster** and **previews by default**: without `--yes` it prints what it would do (server dry run); with `--yes` it does it. The multi-step flows below are sequenced by you (or the AI) and confirmed step by step. Use `--context CTX` to pick the cluster; the scripts say on which cluster each one must run.

## Prerequisites

- Both clusters run Trident Protect and Trident with **ONTAP** backends; the destination storage class is on an SVM **peered** with the source SVM (cluster and SVM peering are done in ONTAP, not here).
- The same bucket is reachable from both clusters. On the **destination** cluster the **source AppVault** (same bucket, prefix and credentials as on the source) and a **destination AppVault** exist in `trident-protect` (`01-appvaults`). For a failback both AppVaults must also exist on the original source cluster; without them Trident Protect cannot find the objects when you promote (lab Scenario 10, two buckets).
- The destination namespace exists (create it empty; the application is created there on failover).
- The source application is defined (`02-applications`) and has a **replication Schedule**: `granularity Custom`, a recurrence rule, `snapshotRetention 2`, `backupRetention 0`. See the schedule example below; `amr-create.sh` warns when none exists.
- Recommended: an additional daily snapshot schedule on the source (7 days retention) so older snapshots exist for reverse operations.

```bash
# source cluster: replication schedule (CLI; verify with --dry-run first)
tridentctl-protect create schedule repl-wp --app wordpress --appvault SRC_VAULT -n wordpress \
  --granularity custom --recurrence-rule $'DTSTART:20220101T000200Z\nRRULE:FREQ=MINUTELY;INTERVAL=5' \
  --snapshot-retention 2 --backup-retention 0 --dry-run
```

## Scripts

| Script | Cluster | What it does |
| --- | --- | --- |
| `amr-create.sh` | destination | wraps `tridentctl-protect create amr` (preview = CLI `--dry-run --output yaml`); `--reverse-of` builds the swapped AMR for a reverse resync; `--allow-older-snapshots`, `--ns-label`, `--ns-annotation`, `--annotation` |
| `amr-status.sh` | destination | table with state, compliance, last/next transfer, error, verdict; `--conditions`, `--updates`, `--wait` |
| `amr-promote.sh` | destination | failover (`desiredState: Promoted`); `--snapshot BASENAME [--allow-older]` |
| `amr-reestablish.sh` | destination | resync (`desiredState: Established`), **discards destination data**, needs `--discard-destination-changes` |
| `amr-shutdown-snapshot.sh` | current source | wraps `tridentctl-protect create shutdownsnapshot` (stops the application) for a planned switch; prints the basename for `amr-promote.sh --snapshot` |
| `amr-delete.sh` | destination | delete the AMR of a promoted application (two independent applications remain) |

`templates/appmirrorrelationship.yaml` shows the resource (placeholders only), for when you prefer `kubectl apply`.

The CLI equivalent of step 1 is `tridentctl-protect create amr NAME --source-app APP --source-app-id UID --source-app-vault V --destination-app-vault V --namespace-mapping SRC:DST --storage-class SC --recurrence-rule RULE -n DEST_NS --context DST` (run it with `--dry-run --output yaml` first). Verified with `--dry-run --output yaml` (2026-12-16): the CLI renders `recurrenceRule` as two lines (DTSTART, RRULE) both for a real newline (`$'...\n...'`, what `amr-create.sh` passes) and for the lab's literal `\n` in double quotes. Still check it in the preview.

## Workflows

### 1. Set up replication
1. Check the prerequisites; list the source application UID: `kubectl --context SRC get application -n NS APP -o jsonpath='{.metadata.uid}'` (or let the script read it with `--source-context`).
2. On the destination: `./amr-create.sh --context DST --name wp-amr -n wordpress --source-appvault SRC_VAULT --dest-appvault DST_VAULT --source-app wordpress --source-context SRC --every-minutes 5 --storage-class DST_SC` (preview), review, add `--yes`.
3. `./amr-status.sh --context DST -n wordpress --wait Established --timeout 900`, then `--conditions` and `--updates` if it does not get there.

### 2. Monitor
`amr-status.sh` verdicts: `OK`; `CHECK: ...` when the last transfer failed, the recurrence rule is not met (no transfer within the window) or an error is reported (the relationship can stay `Established` while `.status.error` says a transfer failed); `waiting` / `promoting` while moving. Dig in with `--conditions` (`LastTransferSucceeded`, `RecurrenceRuleCompliant`, `Transferring`) and `--updates` (AppMirrorUpdate conditions show which step failed; TridentMirrorRelationships are per volume). The source side: AppVault `Available`, Schedule `status.lastScheduleTime`, Snapshots `Completed`.

### 3. Unplanned failover (source lost)
`./amr-promote.sh --context DST --name wp-amr -n wordpress` (preview), then `--yes --wait 600`. The destination volumes become writable and the application is created in the destination namespace. Do **not** also run the source if it comes back: both would write.

### 4. Failover to an older snapshot (data loss)
Pick the snapshot: `tridentctl-protect get appvaultcontent SRC_VAULT --app APP --show-resources snapshot --show-paths` (TIMESTAMP, PATH; the basename is the text after the last `/`). The source schedule must keep more than one snapshot. `./amr-promote.sh ... --snapshot BASENAME --allow-older --yes`. SnapMirror deletes newer destination snapshots. If it hangs in `Promoting` with an error about the snapshot, the allow-older annotation is missing.

### 5. DR test or source recovered, destination changes not needed: resync
Delete schedules that were copied to the destination application, then `./amr-reestablish.sh ... --discard-destination-changes` (preview), `--yes --wait 600`. The destination application is stopped and replication resumes from the source.

### 6. Keep the destination's changes: reverse resync
Cluster P is the promoted side, O the original source (lab Scenario 05).
1. On P: `./amr-delete.sh --context P --name NAME -n NS` (preview, then `--yes`) and delete leftover schedules of the application.
2. On P: take a snapshot of the application (`tridentctl-protect create snapshot ... --app APP --appvault P_VAULT`). The lab used only a snapshot here; a schedule on P is only needed if you want P to keep replicating (the normal direction is rebuilt in workflow 8a).
3. On O: the source namespace must exist (the lab had removed the application's deployment and PVCs but kept the namespace and Application CR). `./amr-create.sh --context O --name NAME-rev --reverse-of NAME --reverse-context P --reverse-ns NS --storage-class O_SC` (preview, then `--yes`). It swaps the AppVaults, namespace mapping and storage class mapping and reads the application UID on P.
4. `amr-status.sh --context O --wait Established`.

### 7. Planned switch (reverse the direction, with downtime) and failback
Cluster A is the source, B the destination.
1. On A: pause the schedules of the application (`04-schedules/scripts/set-schedule-enabled.sh`).
2. On A: `./amr-shutdown-snapshot.sh --context A --name sd1 --app APP --appvault A_VAULT -n NS` (preview, then `--yes`): stops the application, snapshots and replicates. It prints the archive path and its basename.
3. On B: `./amr-promote.sh --context B --name NAME -n NS --snapshot BASENAME --yes --wait 900`.
4. Reverse resync (workflow 6) so A becomes the destination of B. Enable the schedules on B's application.
Failback is workflow 8a.

### 8a. Failback (return to the original cluster)
After a failover to B (workflow 3), with A recovered: run workflow 6 (reverse resync, so A receives B's data), then the planned switch with the roles swapped (ShutdownSnapshot on B, promote on A with `--snapshot BASENAME`), then rebuild the normal direction: delete the reverse AMR on A, take a snapshot and create a replication schedule on A, and create a new AMR on B (the DR namespace on B is still there, no new namespace needed). The source Application UID changes whenever the application is recreated: always read it fresh.

### 9. End replication
`./amr-delete.sh` on the destination of a **promoted** relationship. Deleting a relationship that is still only a mirror is refused (`--even-if-not-promoted` overrides): the destination volumes are then still read-only copies, which the docs do not cover.

## Known limits and open points

- ONTAP only; destination namespace must exist; changing the destination storage class can force PVC recreation; hooks of the application are copied on failover and removed on reverse operations.
- The state names Establishing, Established, Promoting, Promoted appear in real output in the lab repository (YvosOnTheHub/LabNetApp, Scenarios 05, 10, 14, read from a local clone). The condition names come from an internal monitoring page for 25.06 and may differ in other releases; `amr-status.sh` reads them as found.
- No CLI command forces an immediate transfer: each cycle follows `spec.recurrenceRule`. A TridentActionMirrorUpdate created by hand updates the volume mirror only, not the application archive that a promote needs. `kubectl get tamu -n NS` shows the transfers.
- The CLI `create amr` flags (`--source-app-id`, `--storageclass-mapping`, `--ns-label`, `--ns-annotation`, `--transformation*`) are in `references/cli-reference.md`; transformations are not wired into `amr-create.sh`.
