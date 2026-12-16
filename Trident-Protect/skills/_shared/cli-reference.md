# tridentctl-protect reference (version 26.10.0)

Condensed from `tridentctl-protect ... --help` of release 26.10.0. If the installed version differs, run `tridentctl-protect create <kind> --help` and trust that over this file. Flags marked **unverified format** have a value format the help text does not spell out: use the preview (`tp-run.sh`, which runs `--dry-run --output yaml`) to see what will be created.

All commands run through `00-prerequisites/scripts/tp-run.sh [--yes] -- <command>`: no `--yes` = preview only.

## Global flags of every `create`

`--name NAME` (or the positional `[name]`; always give one), `-n/--namespace NS` (CR namespace, default `trident-protect`), `--context CTX`, `--label k=v`, `--annotation k=v` (repeatable), `--dry-run`, `--output yaml|json`, `--as USER`, `--tp-namespace NS`.

Namespace rule: AppVaults in `trident-protect`; every other CR in the **application's namespace** (`-n APPNS`). A restore into a new namespace goes into the destination namespace.

## Read and delete

```
tridentctl-protect get <kind> [name] [-n NS] [-A] [-o table|yaml|json] [--show-full-error] [--show-full-message]
   kinds: all application appvault appvaultcontent appvaulttargets backup backupinplacerestore backuprestore
          exechook exechooksrun resourcebackup schedule snapshot snapshotinplacerestore snapshotrestore ...
tridentctl-protect delete <kind> <name> [-n NS] [--dry-run] [--wait] [--timeout 15m] [--all] [--remove-finalizers]
```

`--remove-finalizers` forces deletion and is not recommended: never use it unless the user asks. `--all` deletes every object of that kind in the namespace: never use it unless the user asks. `get appvaultcontent [appvault-name] [--app APP] [--cluster SOURCE_CLUSTER_NAME] [--show-resources backup|snapshot|all (default backup)] [--show-paths] [--show-uuids] [--desc] [-n trident-protect] [-o table|yaml|json]` lists what is stored in an AppVault, with `--show-paths` the archive paths for restores.

## AppVault

```
create appvault <AWS|GenericS3|OntapS3|StorageGridS3|Azure|GCP> <name> --secret SECRET [flags]
```
- S3 providers (`AWS`, `GenericS3`, `OntapS3`, `StorageGridS3`, all with the same flags): `-b/--bucket`, `-e/--endpoint`, `--iam` (no keys), `--no-tls`, `--proxy-url`, `--root-ca FILE`, `--skip-cert-validation`.
- Endpoint is host[:port] only, no `https://` or path: `-e https://host` gives AppVault state Error "Endpoint url cannot have fully qualified paths" (seen on the GenericS3 OVH test). Use `--no-tls` for plain HTTP.
- `Azure`: `-a/--account`, `-b/--bucket`, `-e/--endpoint`.
- `GCP`: `-b/--bucket`, `-p/--project` (project ID); secret as `-s NAME/KEY` (our Secret key is `credentials`).
- Common: `-s/--secret NAME` (an **existing** Secret in `trident-protect`; for GCP `NAME/KEY`), `--prefix PATH` (path inside the bucket; backup deletions failed with a prefix on older releases, ASTRACTL-34164, now fixed), `--vault-password-secret-ref SECRET` (Secret containing `VAULT_PASSWORD`).
- The Secret is not created by the CLI: `01-appvaults/scripts/create-appvault-secret.sh` creates it from environment variables.

## Application

```
create application <name> -n APPNS
   --namespaces "ns1(key=value),ns2"   namespaces, optional label selector in parentheses
   --csr "group/version/Kind,group/version/Kind"   cluster-scoped resources, comma-separated, e.g. "storage.k8s.io/v1/StorageClass,rbac.authorization.k8s.io/v1/ClusterRole" (core kinds probably "v1/Kind", untested; the CLI does not validate the group, so `storage.k8s.io/v1/PersistentVolume` is accepted but matches nothing). Gives includedClusterScopedResources with an empty labelSelector (all of that kind); for a label selector use templates/cluster-scoped.yaml
   --resource-filter-include '<JSON>'   --resource-filter-exclude '<JSON>'
   --virtual-machines "ns1(vm1,vm2),ns2(vm3)"   KubeVirt; exclusive with --namespaces
```
Filter JSON: `[{"Group":"apps","Kind":"Deployment","Version":"v1","Names":["x"],"Namespaces":["ns"],"LabelSelectors":["app=y"]}]`. Matchers are ORed, the fields of one matcher ANDed. `matchExpressions` are not available: use the YAML template in `02-applications/templates/`. Selective backups: backups and snapshots have no filters, so the Application is the filter (`--namespaces 'ns(app=x)'` with quoted parentheses, or the filters above). Exclude filters with `LabelSelectors` removed all PVCs on 25.06 (ASTRACTL-36521, now fixed); `matchExpressions` NotIn works everywhere. PVC-only needs PersistentVolume and VolumeSnapshotClass too before 26.10 (ASTRACTL-36894). `Group` can be left out for core kinds.

## Snapshot and backup

```
create snapshot <name> --app APP --appvault VAULT -n APPNS
   [--reclaim-policy Retain|Delete] [--skip-unsupported-pvc] [--completion-timeout T]
   [--volume-snapshots-created-timeout T] [--volume-snapshots-ready-to-use-timeout T]
create backup <name> --app APP --appvault VAULT -n APPNS
   [--snapshot NAME] [--full-backup] [--data-mover Kopia|Restic] [--reclaim-policy Retain|Delete]
   [--cleanup-snapshot (default true)] [--skip-unsupported-pvc] [--pvc-bind-timeout-sec N]
```

## Schedule

```
create schedule <name> --app APP --appvault VAULT -n APPNS --granularity hourly|daily|weekly|monthly|custom   (case-insensitive: the CLI accepts `daily` as well as `Daily`)
   --minute M [--hour H] [--day-of-week 0-7] [--day-of-month 1-31] [--recurrence-rule RFC5545 (Custom only)]
   --snapshot-retention N --backup-retention N          (0 = none of that kind; both 0 makes no sense)
   [--snapshot-reclaim-policy Retain|Delete] [--backup-reclaim-policy Retain|Delete]
   [--full-backup-rule Always|"Monday,Thursday"]        (Daily only for weekday lists)
   [--data-mover Kopia|Restic] [--run-immediately] [--enabled=false] [--skip-unsupported-pvc]
```
Granularity fields: Hourly = minute; Daily = hour+minute; Weekly = day-of-week+hour+minute; Monthly = day-of-month+hour+minute. Retention counts are strings in the CR (`"3"`), the CLI takes the number. Schedule times are UTC (confirmed live): tell the user.

## Full and incremental backups

All backups are incremental by default: the first backup of an application creates a repository (Kopia or Restic) in the bucket, later ones add to it. A **full backup** (`create backup --full-backup`, or a schedule's `--full-backup-rule`) starts a **new repository** (path `kopia_YYYYMMDD_HHMMSS` or `restic_...`), so later incremental backups depend on that repository, not on older ones. A long incremental-only chain restores slower, has more fragmented data and a bigger blast radius if one repository is damaged: a periodic full backup limits that.

- Schedule: `--full-backup-rule "Monday,Wednesday,Friday,Sunday"` (Daily granularity, weekday names) or `Always`. The webhook rejects other forms, for example `--granularity Hourly ... --full-backup-rule 17`: `invalid value 17 in annotation protect.trident.netapp.io/full-backup-rule`. The rule is the annotation `protect.trident.netapp.io/full-backup-rule` on the Schedule.
- A backup made as a full backup carries `protect.trident.netapp.io/full-backup: "true"`; the very first backup of a repository (also a full one) has no annotation. `tridentctl-protect get backup` shows neither: use `04-schedules/scripts/backup-chains.sh -n NS [--app A]` (TYPE and REPOSITORY columns).
- Each volume has its own repository (`.status.progress.volumeBackups[].repositoryPath`): an application with two PVs has two.
- **Never delete repository folders in the bucket by hand.** Every backup of a chain needs its repository: in the test, after a repository was removed manually, restoring an incremental backup of it failed ("kopiaVolumeRestore failed ... permanent error", `RollingBack`, then `Failed`).
- Deleting a backup with reclaim policy `Delete` left its Kopia repository in the bucket on older releases (ASTRACTL-34549, now fixed); on an older release check the bucket for orphaned repositories. Restic restores of other backups kept working after deleting incrementals.
- The CLI has no `--full-backup-rule` listing, and generated schedule names differ between `--dry-run` and the real run (`web-2544bm` versus `web-qfr01u`): always pass an explicit name.

## Restores

Common flags: `--appvault`, `--path` (archive path inside the AppVault), `--resource-filter-include/-exclude` (JSON as above), `--transformation`, `--transformation_json`, `--transformationsRuleRef`, `--transformationsClusterRuleRef`, `--additional-exechooks '<JSON array>'`, `--run-archived-exechooks`, `--cleanup-additional-exechooks`, `--cleanup-archived-exechooks`, `--pvc-bind-timeout-sec`, `--ns-annotations-exclusion-add/-remove`, `--skip-all-ns-annotations`, `--skip-all-ns-labels`, `--virtual-machines`.

```
create backuprestore <name> -n DESTNS --backup NS/BACKUP | --appvault V --path P
   (--namespace-mapping src1:dst1,src2:dst2 | --auto-ns-mapping)
   [--destination-app-name N] [--storageclass-mapping oldsc:newsc] [--ns-label k=v] [--ns-annotation k=v]
   [--skip-application-creation] [--max-parallel-restore-jobs 25] [--vault-endpoint URL]
create backupinplacerestore <name> -n APPNS --backup NS/BACKUP | --appvault V --path P      (replaces the running app)
create snapshotrestore <name> -n DESTNS --snapshot NS/SNAP | --appvault V --path P
   --namespace-mapping src:dst[,..]  (required)  [--destination-app-name N] [--storageclass-mapping ...]
create snapshotinplacerestore <name> -n APPNS --snapshot NS/SNAP | --appvault V --path P  (replaces the running app)
create replicatesnapshotrestore|rsr <name> -n DESTNS --replicatesnapshot NS/NAME | --appvault V --path P   (path under .../replication/...)
   --namespace-mapping src:dst[,..] [--destination-app-name N] [--storageclass-mapping ...] [--inplace] + filters
```
`replicatesnapshotrestore` (new namespace) was tested on a Console-connected cluster (data identical, 2 min for a small volume); `--inplace` was not. Always pass `--destination-app-name` for restores into a new namespace: otherwise the Application keeps the source name, and Console shows two applications of that name. A restore into a new namespace creates that namespace itself (no `kubectl create ns`) and also creates an Application for the restored app there. A backup's data mover (Kopia or Restic) is detected from its archive path: don't pass one to a restore. Restore CLI aliases: `br`, `bir`, `sr`, `sir`. In-place restores have no namespace or storage class mapping. Trident Protect disables the application's schedules and stops running operations around an in-place restore itself.

**Storage class mapping** is `--storageclass-mapping oldsc:newsc`. It works for backup restores, also across provisioners (Azure Disk to Azure NetApp Files, see the demo). A **snapshot** restore into a storage class of a *different* backend fails: the new PVC stays Pending ('snapshot not bound'). The restored PVC takes the new class's size rules (a 2Gi PVC became 50Gi on ANF).

Without a name the CLI generates one (`web-ad-wsib1r`): always pass one. `tridentctl-protect wait <kind> <name> -n NS` waits for the final state (seen in the demo, flags not captured; `wait-for.sh` has a timeout).

Archive path of a backup or snapshot: `kubectl get backups.protect.trident.netapp.io NAME -n NS -o jsonpath='{.status.appArchivePath}'` (same for snapshots), or `tridentctl-protect get appvaultcontent VAULT --app APP --show-resources all --show-paths` for objects whose CR no longer exists (other cluster, deleted CR).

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

## Clusters connected to NetApp Backup and Recovery (Console)
- If the cluster runs `trident-protect-connector` and is managed by Backup and Recovery, creating a Backup with `--data-mover Kopia` or `Restic` is denied by the admission webhook: "creation of resources of kind 'Backup' only possible with DataMover 'CBS' with NetApp Backup and Recovery service". Backups then go through CBS (the storage system uploads to the bucket), so the ONTAP system must reach and accept the AppVault bucket. Snapshots are unaffected. Use a standalone Trident Protect install for Kopia/Restic backups.
- The CLI works on Console-connected clusters (community post "tridentctl-protect with NetApp Backup and Recovery", Trident 25.10, not run by us): `create app`, `get app|appvault|schedules|backup|snapshots`, `create backup --app A --appvault V --data-mover CBS -n NS`, `create backuprestore --backup NS/NAME --namespace-mapping a:b --destination-app-name b -n b`. Also named: `create snapshot`, `create replicatesnapshot`, `create snapshotrestore`, `create replicatesnapshotrestore`, `create backupinplacerestore`, `create snapshotinplacerestore`.
- Protection policies must already exist in the Console. An application is protected from the CLI by annotations at creation: `--annotation protect.trident.netapp.io/protection-policy-name=POLICY --annotation protect.trident.netapp.io/protection-command=protect`. Right after that the app shows Protection State Partial / Unhealthy ("Scheduled backup unavailable") until the first backup ran.
- A policy creates two Schedule CRs per application (hourly and daily; retention from the policy). Snapshots use reclaim policy Delete, backups Retain. Only a 3-2-1 (fan-out) policy produces replicated snapshots. On-demand backups show up as restore points in the Console.
- Kopia and Restic are not supported with Backup and Recovery: use `--data-mover CBS`.
- Seen live (26.11.0-console): the policy's Schedule CRs have `granularity: Custom` with a `recurrenceRule` (hour/minute fields are empty), data mover CBS and an `appVaultTargetsRef`; Console schedules also create a ReplicateSnapshot per snapshot (`kubectl get replicatesnapshots.protect.trident.netapp.io -n NS`). Snapshots are named `backup-<uuid>`, backups `custom-<id>-<timestamp>`. Restores into new namespaces appear in the Console Inventory as Unprotected applications and leave a "Removed" entry after the Application CR is deleted (delete it in the Console UI).
- `tridentctl-protect get exechook -A` looked only in `trident-protect` (assumed ignored `-A`): use `kubectl get exechooks.protect.trident.netapp.io -A`. `delete ... --dry-run` prints "Successfully sent deletion request" but deletes nothing.
- A CBS failure shows as `CBSRelationship ... could not be established` on the Backup; the reason is in the Console job monitor (job ID in the message) and in the ONTAP EMS log. The job JSON contains the S3 credentials in clear text: redact before sharing.

## Execution hook

```
create exechook <name> --app APP -n APPNS --action snapshot|backup|restore|failover --stage pre|post
   (--source-file script.sh | --source BASE64) [--arg A]... [--match type:regex]... [--timeout MIN (25)] [--enabled=false]
```
`--match` types: `containerImage`, `containerName`, `podName`, `podLabel`, `namespaceName`; values are RE2 regular expressions. One stage per hook: for pre and post of the same action create two hooks (`<name>-pre`, `<name>-post`). Restore and failover hooks are post only. Arguments are plain text in the CR.

## Not in the CLI (still kubectl)

Waiting for a state (`00-prerequisites/scripts/wait-for.sh`), pausing a schedule or hook (`04-schedules/scripts/set-schedule-enabled.sh`, `06-execution-hooks/scripts/set-hook-enabled.sh`), manual hook runs (`run-hook.sh`), hook results (`hook-results.sh`), `matchExpressions`, Secrets.

## SnapMirror replication (AppMirrorRelationship)

```
create amr|appmirrorrelationship NAME -n DEST_NS --source-app APP --source-app-vault V --destination-app-vault V --recurrence-rule RFC5545   (these four are required)
   [--source-app-id UID] [--desired-state established|promoted]
   [--namespace-mapping SRC:DST] [--storage-class SC | --storageclass-mapping SRC:DST]
   [--ns-label k=v] [--ns-annotation k=v]                     labels/annotations for the new namespaces
   [--transformation ... | --transformation_json ... | --transformationsRuleRef R | --transformationsClusterRuleRef R]
   [--annotation k=v] [--label k=v] [--context CTX] [--dry-run --output yaml]
get amr [NAME] -n NS      delete amr NAME -n NS
patch amr NAME -n NS --desired-state promoted|established [--promoted-snapshot BASENAME] [--context CTX] [--dry-run --output yaml]
```
`patch amr` (failover / resync) sets `spec.desiredState` and `spec.promotedSnapshot` (planned switch); it cannot set the annotation `protect.trident.netapp.io/allow-promotion-with-older-snapshots` (use `create amr --annotation` or `kubectl annotate`) and, as far as we know, cannot clear `promotedSnapshot`. Run against the DESTINATION cluster (`--context`, `-n` = the destination namespace, which must exist). `--source-app-id` is the UID of the Application on the SOURCE cluster (`kubectl get application APP -n NS -o jsonpath='{.metadata.uid}'`); the CLI cannot read it from another cluster. `create shutdownsnapshot|shutdown|ss NAME --app APP --appvault V -n NS [--completion-timeout T] [--skip-unsupported-pvc] [--reclaim-policy P] [--volume-snapshots-created-timeout T] [--volume-snapshots-ready-to-use-timeout T]` exists (user's `--help`); `get shutdownsnapshot` is used in the lab repository. `07-replication/scripts/amr-*.sh` wrap these. Flags above are from `create amr --help` (user-supplied); the recurrence rule may be passed with a real newline or the lab's literal `\n` in double quotes: both render as two lines (dry run verified).
