---
name: trident-protect-restore
description: Restore Kubernetes applications with NetApp Trident Protect using the tridentctl-protect CLI - full and partial restores from backups or snapshots, to a new namespace, in place (BackupInplaceRestore, SnapshotInplaceRestore), or to another cluster, with namespace mapping for multi-namespace apps, storage class mapping and migration to another storage class, and resource filters (include or exclude kinds, names, labels). Use this skill whenever the user wants to restore, recover, roll back, clone, migrate or test a restore of a Trident Protect backup or snapshot, mentions BackupRestore, SnapshotRestore, BackupInplaceRestore, SnapshotInplaceRestore, appArchivePath, namespace mapping, storage class mapping or migration (move PVCs to another storage class or backend, for example Azure Disk to Azure NetApp Files), resource filter, disaster recovery to another cluster, or "restore only the PVC/deployment/secret", single VM restore, KubeVirt, OpenShift Virtualization, replicated snapshot, ReplicateSnapshot, resource transformations (ResourceTransformationRule, scale up replicas on restore), even if they don't say "skill".
---

# Trident Protect: restores

**Experimental.** New-namespace restores (snapshot, backup, replicated snapshot), a PVC-only filter and an in-place snapshot restore were tested live on 26.10 and 26.11.0-console (see `references/tested-status.md`); everything else here is untested. Tell the user at the start. Restores can replace a running application: be more careful here than anywhere else, and prefer a test namespace first.

Backups and snapshots are made with `trident-protect-backup`; post-restore hooks with `trident-protect-hooks`. Read `references/conventions.md` first; flags are in `references/cli-reference.md`.

## Scripts (run from their `scripts/` folder)

| Script | Use |
| --- | --- |
| `00-prerequisites/scripts/tp-run.sh [--yes] -- create ...` | preview, then run a restore |
| `00-prerequisites/scripts/wait-for.sh` | wait for `Completed` |
| `06-execution-hooks/scripts/hook-results.sh` | what hooks did during the restore |

## Which command

| Source | Target | Command (CR namespace) |
| --- | --- | --- |
| backup | new namespace(s) | `create backuprestore` (`-n` destination namespace) |
| backup | same namespace, replacing the app | `create backupinplacerestore` (`-n` app namespace) |
| snapshot | new namespace(s) | `create snapshotrestore` (`-n` destination namespace) |
| snapshot | same namespace, replacing the app | `create snapshotinplacerestore` (`-n` app namespace) |
| replicated snapshot (`.../replication/...` in the bucket; Console schedules make them) | new namespace(s) | `create replicatesnapshotrestore` (`-n` destination namespace; `--replicatesnapshot NS/NAME`; `--inplace` untested) |

## Workflow

1. **Look up**: `tridentctl-protect get backup|snapshot -n APPNS` (state `Completed`), `get appvault`. Ask what to restore (everything or part), from which backup or snapshot, to where. Name the kubectl context.
2. **Pick the least dangerous option.** Offer a restore into a new namespace first (it is also how to test a backup). In-place restores replace the running application: use them only if the user chose it and understands what it replaces.
3. **Build the command**, always with an explicit name (`restore-shop-20261209-1741`):
   - source: `--backup NS/NAME` or `--snapshot NS/NAME`; without a CR (other cluster, deleted CR): `--appvault V --path ARCHIVEPATH` (path from `kubectl get backups.protect.trident.netapp.io NAME -n NS -o jsonpath='{.status.appArchivePath}'` on the source cluster, or `tridentctl-protect get appvaultcontent VAULT --app APP --show-resources all --show-paths`, which lists backups and snapshots with their paths and also works on a destination cluster)
   - new namespace: `--namespace-mapping src:dst[,src2:dst2]` (all namespaces of a multi-namespace application), `--auto-ns-mapping` for same-name namespaces on another cluster (backup restores); `--destination-app-name` (always pass one for a restore into a new namespace: otherwise the Application keeps the source name and two applications of that name exist, also in the Console), `--storageclass-mapping oldsc:newsc` (backup restores only for a different backend; see storage class migration)
   - partial: `--resource-filter-include` or `--resource-filter-exclude` with the JSON in the reference (kinds, names, labels, namespaces). Demo results: excluding `Secret` restores an app that can't start (secret not found); including only `Secret` restores just the Secrets; excluding `PersistentVolumeClaim` and `PersistentVolume` (with `--skip-application-creation`) gives pods that stay Pending. Say what the filter will leave out before the user confirms
   - other: `--ns-label`, `--ns-annotation`, `--skip-application-creation` for a throw-away test, `--transformation_json`/`--transformation` or a rule CR (`--transformationsRuleRef` / `--transformationsClusterRuleRef`, see Resource transformations in references/cli-reference.md)
   The CLI creates the destination namespace itself (tested), and an Application for the restored app in it. A restore copies no schedules, snapshots, backups or hooks. For another cluster the destination namespace and application must not exist yet.
4. **Preview** (`tp-run.sh -- create ...`), show it, say what will be created and, for in-place, what is replaced. Get an explicit yes, then `--yes`.
5. **Verify**: `wait-for.sh --kind backuprestore|backupinplacerestore|snapshotrestore|snapshotinplacerestore|replicatesnapshotrestore --name N -n NS --timeout 3600`; then `hook-results.sh` if hooks ran, and check the restored pods and PVCs. A timeout is not a failure. Typical times for a small volume: snapshot restore under 30 s, replicated-snapshot restore about 2 min, backup restore about 4 min, in-place snapshot restore about 2 min. **Check the data**, not only the pods: compare a file listing or checksum (`sha256sum`) of a file in the source and the copy, read-only on both sides. An empty volume proves nothing, and a snapshot or backup only holds what existed when it was taken (check its timestamp). Data-mover restores (backup, replicated snapshot) created PVCs of size `2147483647` bytes instead of `2Gi` in the test; the data was fine, say so if you see it.

## Storage class migration (PVCs to another storage class or backend)

Use a **backup restore** with `--storageclass-mapping oldsc:newsc`. A snapshot restore into a class of a different backend fails (the PVC stays Pending, "snapshot not bound"). Plan for a short outage: the data is copied, so quiesce the application first.

1. **Check**: `kubectl get sc` shows both classes; the application covers everything in the namespace (`tridentctl-protect get application`).
2. **Quiesce** the source (for example `kubectl -n NS scale deployment/APP --replicas=0`; name what you scale and ask first).
3. **Backup** with `create backup NAME --app A --appvault V -n NS --reclaim-policy Retain`, then wait for `Completed`. Never go on if it isn't.
4. **Option 1, clone into a new namespace** (original stays): `create backuprestore NAME -n NEWNS --backup NS/NAME --namespace-mapping NS:NEWNS --storageclass-mapping oldsc:newsc`. The clone comes up with the quiesced replica count: scale it up, then check the data (`ls`, `df` in the pod). The new PVC follows the new class's size rules (for example 2Gi becomes 50Gi on ANF). Tell the user, then decide together what happens to the original.
5. **Option 2, same namespace name**: this **deletes the original namespace**, so it needs the user's explicit yes after you name the namespace and everything in it, and after you have confirmed the backup is `Completed` and what the Application does not cover (it is lost with the namespace). The Backup CR is deleted with the namespace, so first save the path: `kubectl get backups.protect.trident.netapp.io NAME -n NS -o jsonpath='{.status.appArchivePath}'`. Then `kubectl delete ns NS`, then `create backuprestore NAME -n NS --appvault V --path SAVEDPATH --namespace-mapping NS:NS --storageclass-mapping oldsc:newsc`. Scale up, check the data. The Application CR returns; the Backup CR does not, but `get appvaultcontent V --app A` still lists the backup.
6. **After**: execution hooks are backed up and restored with the application; **schedules are not**, recreate them (`trident-protect-backup`). The old PVs are gone with the namespace or still in the original (option 1): don't delete anything the user didn't name.

## Resource transformations (scale up, change values on restore)
Use for "scale replicas on restore" and similar. `kind` is case-sensitive and `value` must be typed correctly (`2`, not `"2"`), or nothing changes silently: verify `transformations:` in the preview. Namespaced `ResourceTransformationRule` must exist in the destination namespace (create it first, templates in `05-restore/templates/`); a rule in the source namespace hangs the restore. Cluster rules: `--transformationsClusterRuleRef`. Only snapshotrestore was tested.

## KubeVirt VMs
Restore one VM from a multi-VM snapshot with `--virtual-machines "ns(vm)"` plus `--namespace-mapping` (see KubeVirt VMs in references/cli-reference.md). Only snapshotrestore was tested.

## Console-connected clusters (Backup and Recovery)
Console owns the application, its policy, AppVault, schedules, snapshots and backups: restore from them, but into a new namespace, never in place into the protected application, and don't touch its Schedules or the AppVault. List restore points with `get snapshot|backup -n APPNS` and `kubectl get replicatesnapshots.protect.trident.netapp.io -n APPNS` (Console schedules create one per snapshot). A restored application shows up in the Console Inventory as Unprotected; deleting its Application CR leaves a "Removed" entry that must be deleted in the Console UI (say so before starting a test). `--skip-application-creation` may avoid the entry but is untested.

## Guardrails

- A restore into an existing namespace does not change resources that already exist there: for a full restore use a new namespace. Never delete namespaces, PVCs or Applications to "make a restore work" without asking.
- Another cluster needs Trident Protect there, the same AppVault (bucket, credentials, vault/data mover password) and the destination context.
- Qtree volumes: snapshot restores are not supported, backup restores are.
- Report the final state and what wasn't verified.
