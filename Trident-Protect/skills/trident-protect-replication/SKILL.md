---
name: trident-protect-replication
description: Replicate a Kubernetes application between two clusters with NetApp Trident Protect and SnapMirror - create an AppMirrorRelationship (AMR), monitor its health, fail over (promote), resync, reverse resync, planned switch with a ShutdownSnapshot, failback, failover to an older snapshot, and delete the relationship. Wraps tridentctl-protect create amr, patch amr and create shutdownsnapshot with checks and previews. Use this skill whenever the user mentions SnapMirror replication, AppMirrorRelationship, AMR, disaster recovery or DR of an application, failover, failback, promote, reverse replication, ShutdownSnapshot or application mirroring with Trident Protect, even if they don't say "skill".
---

# Trident Protect: SnapMirror replication

**Experimental: the scripts were only tested against a stub kubectl, never on a live cluster or ONTAP.** Tell the user at the start. Failover, resync and the shutdown snapshot change or stop running applications and can lose data.

Read `references/conventions.md` first. The full procedure, prerequisites and limits are in `07-replication/README.md`; resource fields are in `references/crd-cheatsheet.md`.

## Scripts (in `07-replication/scripts/`, each previews unless `--yes`)

| Script | Cluster | Use |
| --- | --- | --- |
| `amr-create.sh` | destination | create the AMR through `tridentctl-protect create amr`; `--reverse-of` for a reverse resync |
| `amr-status.sh` | destination | health table, `--conditions`, `--updates`, `--wait STATE` |
| `amr-promote.sh` | destination | failover; `--snapshot BASENAME [--allow-older]` |
| `amr-reestablish.sh` | destination | resync, discards destination data (`--discard-destination-changes`) |
| `amr-shutdown-snapshot.sh` | current source | planned switch through `create shutdownsnapshot`, STOPS the application |
| `amr-delete.sh` | destination | end replication of a promoted AMR |

## Workflow

1. **Ask which scenario**: set up, status, unplanned failover, planned switch, DR test (resync), keep-changes (reverse resync), failback, older snapshot, end. Ask for the two cluster contexts and which one is the source now.
2. **Check prerequisites** (README): ONTAP with peered SVMs, source AppVault also on the destination cluster, destination namespace exists, source has a Custom schedule (snapshotRetention 2, backupRetention 0). The scripts check what they can.
3. **One step at a time**: run the script without `--yes`, show the user the preview, get a yes, re-run with `--yes`. Each script names the cluster it runs on: pass `--context`. Verify with `amr-status.sh` and report what you saw.
4. **Multi-step flows** (reverse resync, planned switch, failback) follow the README workflows in order; confirm each step. Never skip the pause of source schedules or the leftover-schedule cleanup.
5. After a failover, tell the user the source application is not stopped and must not write too.

## Not this skill
ReplicateSnapshots and `create replicatesnapshotrestore` (Console schedules, restores from the bucket) are a different feature: use `trident-protect-restore`. This skill is about AppMirrorRelationships (SnapMirror between clusters).

## Guardrails

- Data loss steps (`amr-reestablish.sh`, `--allow-older`) and downtime steps (`amr-shutdown-snapshot.sh`): spell out the consequence and get an explicit yes for that step.
- Never print or ask for AppVault credentials; AppVault Secrets are handled by `trident-protect-setup`.
- The condition names come from a 25.06 monitoring page and may differ per release: report what the cluster shows. `tridentctl-protect get amr` and `delete amr` also work.
- For a failback both AppVaults must exist on both clusters; the source Application UID changes when the application is recreated.
- Say what was not verified.
