# 05 Restores

| Source | Target | Command (`-n` = CR namespace) |
| --- | --- | --- |
| backup | new namespace(s) | `create backuprestore NAME -n DESTNS --backup NS/BACKUP --namespace-mapping src:dst` |
| backup | in place (replaces the app) | `create backupinplacerestore NAME -n APPNS --backup NS/BACKUP` |
| snapshot | new namespace(s) | `create snapshotrestore NAME -n DESTNS --snapshot NS/SNAP --namespace-mapping src:dst` |
| snapshot | in place (replaces the app) | `create snapshotinplacerestore NAME -n APPNS --snapshot NS/SNAP` |

The CLI creates the destination namespace and an Application for the restored app in it. Run them with `00-prerequisites/scripts/tp-run.sh` (preview, then `--yes`), and wait with `wait-for.sh --kind backuprestore ... --timeout 3600`.

```bash
./tp-run.sh -- create backuprestore restore-shop -n shop-restored --backup shop/bkp-shop-1 --namespace-mapping shop:shop-restored
```

- **Multi-namespace application**: map every namespace, `--namespace-mapping shop:shop-r,shop-db:shop-db-r`. The namespace that hosts the restore CR (`-n`) is your choice; ask the user.
- **Selective restore** (`--resource-filter-include` / `--resource-filter-exclude`, JSON with `Kind`, `Version`, optional `Group`, `Names`, `Namespaces`, `LabelSelectors`):
  - without Secrets: `--resource-filter-exclude '[{"Kind":"Secret","Version":"v1"}]'`. The app won't start (`CreateContainerConfigError`, secret not found): useful only when the secrets already exist or come from elsewhere;
  - only Secrets: `--resource-filter-include '[{"Kind":"Secret","Version":"v1"}]'` restores nothing but the Secrets;
  - without PVCs and PVs: `--resource-filter-exclude '[{"Kind":"PersistentVolumeClaim","Version":"v1"},{"Kind":"PersistentVolume","Version":"v1"}]'`, usually with `--skip-application-creation`; the pods stay Pending until a PVC exists, and the source volumes are untouched.
  - tested (26.10, snapshot and backup restores of a two-namespace app): include by `Kind` + `LabelSelectors` + `Namespaces` (source namespace names) and exclude by `Kind` + `LabelSelectors` work. The CLI writes `resourceSelectionCriteria` Include or Exclude with `resourceMatchers`. The second mapped namespace is still created (empty) and the new Application lists all mapped namespaces.
- **Other cluster or deleted CR**: `--appvault V --path ARCHIVEPATH` instead of `--backup`/`--snapshot`; the AppVault must exist on the destination cluster with the same bucket, credentials and password. Path: `kubectl get backups.protect.trident.netapp.io NAME -n NS -o jsonpath='{.status.appArchivePath}'` on the source, or `tridentctl-protect get appvaultcontent VAULT --app APP --show-resources all --show-paths`, which also works on the destination cluster.
- **Storage class migration**: `--storageclass-mapping oldsc:newsc` on a **backup** restore moves the PVCs to another class, also another backend (Azure Disk to Azure NetApp Files in the demo). A snapshot restore into a class of a different backend fails (PVC stays Pending). Quiesce the app first, back up with `--reclaim-policy Retain`, restore into a new namespace, or, to keep the namespace name, save `.status.appArchivePath`, delete the namespace and restore with `--appvault --path --namespace-mapping ns:ns`. Schedules are not restored; hooks are. The restored PVC follows the new class's size rules. Tested on the same ONTAP backend (`ontap-rtp-a800-nas` to `ontap-rtp-a800-nas-economy`, two-namespace backup restore): PVCs and PVs got the new class and the data came along.
- Also: `--destination-app-name`, `--ns-label`, `--ns-annotation`, `--skip-application-creation`, `--transformation...`, `--additional-exechooks`.
- In-place restores replace the running application, and Trident Protect disables the application's schedules and stops running operations around them. A restore into an existing namespace doesn't change resources that already exist there: use a new namespace for a full restore. For an application over several namespaces give one mapping per namespace, comma-separated: `--namespace-mapping pu-ml-a:pu-ml-a-r,pu-ml-b:pu-ml-b-r` with `-n` one of the destination namespaces (tested for snapshot and backup restores). In our tests an in-place restore recreated the PVC object (new UID), so the next backup started a new Kopia repository path and showed as `full (baseline)` in `backup-chains.sh`; the one after it was incremental again.
- Qtree volumes: snapshot restores are not supported, backup restores are.

Results: `tridentctl-protect get backuprestore|... -n NS`, and `06-execution-hooks/scripts/hook-results.sh` for hooks.

## Resource transformations (restores, 26.06+)
- Inline JSON (repeatable): `--transformation_json '{"resource":{"group":"apps","version":"v1","kind":"Deployment","name":"alpine"},"operations":[{"op":"replace","path":"/spec/replicas","value":2}]}'`
- Inline short form (repeatable): `--transformation 'apps,v1,Deployment,alpine:replace{"path":"/spec/replicas","value":2}'`
- Pitfalls: `kind` is case-sensitive (`Deployment`, not `deployment`); `value` must have the right type (`2`, not `"2"`). Otherwise the restore silently ends Completed with no change. The short form `replace{"/spec/replicas":"2"}` fails to parse or gives an empty path. Always check `transformations:` (path, value, kind) in the dry-run YAML.
- Rule CRs: `ResourceTransformationRule` (namespaced) via `--transformationsRuleRef NAME`; `ResourceTransformationClusterRule` via `--transformationsClusterRuleRef NAME`. Templates in `05-restore/templates/`. A namespaced rule must live in the DESTINATION namespace (create it first); in the source namespace the restore hangs in Running (controller cannot watch the rules cluster-wide). Cluster rules must exist on the target cluster for cross-cluster restores.
- Tested (26.06, snapshotrestore only): scale a Deployment to 2 replicas. Not tested: backup restores, in-place restores.

## KubeVirt VMs (OpenShift Virtualization, 26.06)
- Two mutually exclusive application modes (exactly one per Application):
  - VM-scoped: `--virtual-machines "pu-vm1(pu-vm1),pu-vm2(pu-vm2)"` (`ns(vm1,vm2)`, several namespaces possible) gives `includedVirtualMachines`. The app may live in one namespace (`-n`) while covering VMs in several.
  - Namespace-based: `--namespaces "pu-vm1(protect=true),pu-vm2(protect=true)"` (quote the parentheses). Only the VirtualMachine CR needs the label; DataVolumes, PVCs, Secrets and ConfigMaps are collected automatically. Labeling another VM later includes it in the next snapshot.
- Dependent VM resources are collected automatically. Filesystems are frozen and unfrozen around snapshots (`status.vmSnapshotProgress`).
- Single-VM restore: `create snapshotrestore --virtual-machines "pu-vm1(pu-vm1)" --namespace-mapping pu-vm1:pu-vm1-restore --snapshot NS/NAME -n pu-vm1-restore` (add `--skip-application-creation` for a test restore). The CR gets `includedVirtualMachines`. Tested: snapshotrestore (VM running in the new namespace in about 85 s). Backup restores and in-place restores are untested.
- Dynamic VM selection: use namespace + label selector. With `resourceFilter` on Trident Protect before 26.10 the snapshot also froze the unlabeled VM (ASTRACTL-37956, fixed in 26.10).
- To see which VMs a snapshot or backup holds you need the Snapshot/Backup CR (`.status.vmSnapshotProgress`, `.status.volumeSnapshots`); `get appvaultcontent` does not list VMs.
- Demo results from 26.06, not run by us.

