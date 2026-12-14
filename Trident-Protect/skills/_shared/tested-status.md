# What has been tested

Status as of 2026-12-09. **Nothing here has been run against a live Kubernetes cluster with Trident Protect installed.** Update this file (in `skills/_shared/`, then run `skills/sync.sh`) when a test result changes.

The skills were first built as hand-written `kubectl` scripts and then moved to the `tridentctl-protect` CLI (release 26.10.0). The CLI is NetApp's own and builds the CRs, which removes most of the untested CR-building code. What remains is thin.

## What was verified

| Check | Result |
| --- | --- |
| `tridentctl-protect create <kind> --help` of appvault (AWS, GenericS3, OntapS3, StorageGridS3, Azure, GCP), `get appvaultcontent`, application, snapshot, backup, schedule, backuprestore, backupinplacerestore, snapshotrestore, snapshotinplacerestore, exechook, plus `get` and `delete` help, release 26.10.0, copied into `references/cli-reference.md` | done 2026-12-09 (output pasted from a real install; the CLI flags are real, their effect on a cluster is not tested) |
| Command forms cross-checked against a NetApp-internal CLI demo run (Confluence page "New Trident protect workflows demo - CLI-based", Trident Protect 25.10): AppVault from an Azure Secret, single-namespace application, snapshot, Kopia and Restic backups (`--snapshot`, `--data-mover Restic`), daily schedule, snapshot and backup restores to a new namespace, in-place restores, `get appvaultcontent --show-paths` and a cross-cluster `backuprestore` with `--appvault --path --context` | done 2026-12-09 (a demo of the older release; not run by us) |
| Full and intermediate full backups (demo page "Test intermediate full backups", Trident Protect 25.06 and 25.10, AKS, Azure NetApp Files): daily schedule with `--full-backup-rule "Monday,Wednesday,Friday,Sunday"` for Kopia and Restic, a full backup starts a new repository (`kopia_...`/`restic_...` path), annotation `full-backup: "true"`, hourly rule `17` rejected by the webhook, restore of an incremental backup failed after its repository was deleted by hand | done 2026-12-10 (demo runs, not run by us) |
| `backup-chains.sh` against a stub kubectl (full, baseline and incremental classification, app filter) | passed |
| Selective backups and restores (demo page "Selective backup & restore examples" and "IBX - Restore without PV/PVC", Trident Protect 25.06; ASTRACTL-36521, 36894, 34549 and 36589 are reported fixed, not re-tested by us): label-selected application, PVC-only application, exclude Secret and include only Secret restores, restore without PVC and PV, `matchExpressions` NotIn workaround for ASTRACTL-36521; the PV/VolumeSnapshotClass requirement gone in 26.10 (ASTRACTL-36894, not tested by us) | done 2026-12-10 (demo runs, not run by us) |
| `bash -n` of all scripts, `--help` of the scripts | passed |
| `tp-run.sh` against a stub CLI: preview adds `--dry-run --output yaml`, nothing runs without `--yes`, delete previews with `--dry-run`, other verbs are refused | passed |
| `create-appvault-secret.sh` dry run: Secret YAML with values redacted, input validation | passed |
| `check-env.sh` against stub tools | passed |
| Storage class migration (demo page "Storage class migration", Trident Protect 25.02, AKS): backup restore with `--storageclass-mapping managed-csi:azure-netapp-files-standard` into a new namespace, and into the same namespace after deleting it using `--appvault --path`; a snapshot restore with the same mapping failed (PVC Pending) | done 2026-12-10 (a demo run, not run by us) |
| bash 3.2 (macOS default) | **not run**; the scripts avoid bash 4 features |
| shellcheck | **not run** |

## Not verified against a live system (treat as untested)

| Area | Why it matters |
| --- | --- |
| `--prefix` on an AppVault | ASTRACTL-34164 (backup deletions failed with a prefix) is reported fixed; not re-tested by us |
| Every `create` and `delete` on a real cluster | The CLI's behaviour is documented by NetApp, but none of these runs was observed here |
| Value formats the help does not spell out: multiple labels in `--namespaces "ns(k=v,k2=v2)"`, `--match` for several criteria | Check the preview YAML first |
| `.status.state` values `Completed`, `Failed`, `Error` (operations) and `Available` (AppVault) used by `wait-for.sh` | Taken from documentation examples, not observed. If a state differs the wait times out; read `tridentctl-protect get <kind> <name> -o yaml` |
| `.status.appArchivePath` for restore paths | Documented in the NetApp restore pages |
| AppVault Secret keys written by `create-appvault-secret.sh` (`accessKeyID`, `secretAccessKey`, `sessionToken`, `accountKey`, `credentials`) and which key `--vault-password-secret-ref` (`VAULT_PASSWORD`) versus `dataMoverPasswordSecretRef` (`KOPIA_PASSWORD`/`RESTIC_PASSWORD`) the installed controller honors | Check `kubectl explain appvault.spec` and the preview |
| Multi-namespace restore CR placement | Resolved: the user chooses the namespace for the restore and other Trident Protect CRs |
| What an in-place restore does to resources that exist in the namespace but not in the backup | Not documented |
| What `delete schedule` does to the snapshots and backups the schedule created | Not documented |
| `run-hook.sh` (ResourceBackup + ExecHooksRun manual run) and `test-hook.sh` (kubectl cp + exec, needs `tar` in the container) | Documentation mixes `tridentctl` and `tridentctl-protect` and path naming |
| `set-schedule-enabled.sh`, `set-hook-enabled.sh` (kubectl patch of `spec.enabled`) | |
| Failover hooks, AppVaultTargets (BnR-managed) | Not covered by the skills or not testable without the setup |

## Resource transformations (26.06 demo results, not run by us)
- JSON and short-form `--transformation` scale a Deployment on snapshotrestore; wrong `kind` case or string value silently does nothing.
- Namespaced rule works only in the destination namespace; cluster rule works. Backup restores and in-place restores with transformations are untested.

## KubeVirt VMs (26.06 demo results, not run by us)
- `--virtual-machines` application, namespace+label application, snapshot, and single-VM snapshotrestore into a new namespace worked. Backups and in-place restores of VMs untested. ASTRACTL-37956 (resourceFilter froze the unlabeled VM) is fixed in 26.10; seen on 26.06.

## Live test 2026-12-10 (Trident Protect 26.10.0, cluster pu-ocp1, run by the user)
- `check-env.sh` ran cleanly. `create-appvault-secret.sh --kind s3` created the Secret (keys `accessKeyID`, `secretAccessKey`).
- `tp-run.sh` preview/`--yes` create and delete of a GenericS3 AppVault (OVH, bucket `pu-sk-test-bucket`) worked; state became Available after about 15 s.
- Finding: endpoint with `https://` gives state Error "Endpoint url cannot have fully qualified paths"; use the host only. A failed AppVault was deleted and recreated.
- Application `pu-alpine` (`--namespaces pu-alpine`, one Deployment + one 2Gi RWX PVC) became Ready in 2 s. Snapshot `pu-alpine-snap1` into the AppVault Completed in about 2 min; reclaim policy shows Delete (default, not written in the CR).
- `wait-for.sh --kind snapshot` printed "Completed" (the `Completed` regex matches). Its exit code was not captured (the `echo $?` came after a different command). Its `Available` path for AppVaults was not shown either.

- Backup `pu-alpine-bkp1` (default data mover, ONTAP NAS PVC, cluster connected to the Console via trident-protect-connector) FAILED at VolumeBackupsCompleted: "CBSRelationship ... cloud backup relationship could not be established ... Failed to perform modify panoramic protection for System". The Console job (service CBS, S3_COMPATIBLE provider) carried the AppVault's endpoint, bucket and credentials, so the AppVault is correlated; the failure happens later on the ONTAP side. Root cause not yet found (suspects: ONTAP cannot reach or trust the OVH endpoint, S3-compatible target limits).
- `--data-mover Kopia` on this Console-connected cluster is denied by the admission webhook (only CBS is allowed). Kopia/Restic backups need a standalone install.
- Security: the Console job JSON contains the S3 access key and secret in clear text. Never paste it into a chat or ticket without redacting.

- `--csr "storage.k8s.io/v1/StorageClass,rbac.authorization.k8s.io/v1/ClusterRole"` dry-run (user-supplied output): produces `includedClusterScopedResources` with `groupVersionKind` and an empty `labelSelector`. Format confirmed; real run and core kinds (`v1/...`) not tested.

## Console-connected clusters (community post, not run by us)
- Source: community.netapp.com "CLI support in NetApp Backup and Recovery for Kubernetes" (Trident 25.10, Azure AppVault, ONTAP NAS). CBS on-demand backup, restore into a new namespace and annotation-based policy assignment worked there. Our own CBS backup to an OVH S3-compatible AppVault failed on ONTAP (see above), so the target type may matter.

- `install-protect.sh`: tested against stub helm/kubectl only (preview, `--yes`, refusal of Console chart, refusal of cbs values). Not run against a real cluster or the real Helm repository; the install docs pin chart 100.2610.0 (standalone; the 100.2611.0 chart seen on pu-ocp1 is the Console flavor). Command pattern matches the docs: `helm ... trident-protect netapp-trident-protect/trident-protect --set clusterName=NAME --version V --create-namespace --namespace trident-protect`; the script uses `helm upgrade --install --wait`.

- `create-appvault-secret.sh --aws-profile P`: tested against a fake credentials file (CRLF, quotes, spaces around `=`, session token, wrong profile, non-s3 kind). Dry run against the real `~/.aws/credentials` (profile pu-ovh) by the user: "using profile" printed, values redacted.

- Standalone 26.10.0 on pu-ocp1 (no Console connector): AppVault GenericS3 on OVH Available in 12 s; snapshot `pu-alpine-snap1` Completed in about 18 s; Kopia backup `pu-alpine-bkp1` of the 2Gi RWX ONTAP NAS PVC Completed in about 2 min (reclaim policy Retain by default). `wait-for.sh` exit code 0 on Completed for snapshot and backup.
- `get appvaultcontent ... --show-resources all` listed the new snapshot and backup with CLUSTER pu-ocp1, plus a stale entry for the earlier failed Console-path backup of the same name (empty CLUSTER, state Failed): a Retain backup leaves its archive in the bucket.
- `backup-chains.sh` against the real cluster: TYPE `full (baseline)` is right for the first backup, but the REPOSITORY column printed only `kopia`, not a folder like `kopia_YYYYMMDD_HHMMSS`: the real `repositoryPath` format differs from my assumption. Real value on 26.10: `<app>_<uid>/kopia/<ns>/<pvc>_<uid>/` (no timestamp folder). The script now shows the path without the app folder plus `status.latestRepositoryTimestamp`; confirmed with a real full backup (bkp1 baseline, bkp2 incremental, bkp3 `--full-backup`): the first repository folder is plain `kopia` (timestamp `default`); the full backup got a new folder `kopia_20261211_120317` and that timestamp. `backup-chains.sh` showed full (baseline) / incremental / full correctly. Not yet seen: an incremental after the full backup (expected in the new `kopia_...` folder).

- `create backup --snapshot NAME --cleanup-snapshot=false` (backup from an existing snapshot, standalone 26.10.0): CR got `snapshotRef`, backup Completed in about 4 min, the snapshot `pu-alpine-snap1` was still there afterwards, and `backup-chains.sh` showed it as incremental in the newest repository (`kopia_20261211_120317`, after the full backup). Not tested: the default `--cleanup-snapshot` (true) with `--snapshot` (does it delete the given snapshot?), and a restore from this backup.

- `create backuprestore --backup NS/NAME --namespace-mapping a:b --destination-app-name b -n b` (standalone 26.10.0, restore of the backup made from a snapshot): the CLI created the destination namespace `pu-alpine-restore` and an Application there (Ready); restore Completed (`wait-for.sh` exit 0); Deployment 1/1 and the 2Gi RWX PVC Bound within about 30 s. File contents of the restored volume were not compared with the original.

- Schedule `pu-alpine-daily` (Daily 02:30, snapshot/backup retention 3, `--data-mover Kopia`, `--full-backup-rule Sunday`, `--run-immediately`; standalone 26.10.0): the first run started within seconds. Scheduled objects are named `daily-<hash>-<UTC timestamp>`; the snapshot has reclaim policy Delete, the backup Retain. The scheduled backup Completed and `backup-chains.sh` showed it as incremental in the newest repository (same chain as manual backups). Not tested: whether the schedule times are UTC (the object names use UTC), the Sunday full-backup rule firing, retention pruning (and what pruning a Retain backup does to the data in the bucket), `set-schedule-enabled.sh`.

- `create backupinplacerestore NAME --backup NS/BACKUP -n APPNS` (standalone 26.10.0, throwaway copy `pu-alpine-restore`, backup taken of that copy, no namespace mapping): Completed (`wait-for.sh --kind backupinplacerestore` exit 0), pod recreated, marker file present at backup time was back (original mtime kept) and the file created after the backup was gone. The CR goes in the application namespace; the preview showed the archive path of the application's own backup. Not tested: in-place restore with an enabled schedule (pause/resume), `snapshotinplacerestore`, in-place restore with resource filters.
- `set-schedule-enabled.sh --enabled false`: ENABLED showed false afterwards (`--enabled true` not run).

- Second cluster (AKS, standalone Trident Protect chart 100.2610.0, `azure-netapp-files-standard` default): `create-appvault-secret.sh --aws-profile` created the Secret; AppVault GenericS3 on the same OVH bucket reached Available (`wait-for.sh` exit 0). `get appvaultcontent --cluster` needs a cluster name as value.

- Cross-cluster restore (pu-ocp1 ONTAP to AKS with Azure NetApp Files, both standalone 26.10.0): the AKS cluster got its own Secret and an AppVault on the same OVH bucket; `get appvaultcontent pu-sk-test --app pu-alpine --cluster pu-ocp1 --show-resources backup --show-paths` listed the five backups of pu-ocp1 with their archive paths; `create backuprestore --appvault V --path <archive path> --namespace-mapping pu-alpine:pu-alpine-xrest --storageclass-mapping ontap-rtp-a800-nas:azure-netapp-files-standard --destination-app-name ... -n pu-alpine-xrest` of the full backup bkp3 Completed in under a minute (`wait-for.sh` exit 0), Deployment 1/1, new Application Ready. The 2Gi PVC came up as **50Gi** on `azure-netapp-files-standard` (ANF minimum volume size), Bound. The source volume was empty in that run; see the next entry for an incremental backup with real data.

- Incremental backup restored across clusters, with data (standalone 26.10.0, throwaway copy `pu-alpine-restore` on pu-ocp1 to AKS): two random files (5 MB and 3 MB) and their md5 files were written on the source; `backup-chains.sh` showed `pu-copy-bkp3` as `incremental` in the same repository path as its baseline `pu-copy-bkp2`. On AKS, `get appvaultcontent ... --cluster pu-ocp1 --show-resources backup --show-paths` listed the archive and `create backuprestore --path <archive of the incremental> --namespace-mapping ... --storageclass-mapping ontap-rtp-a800-nas:azure-netapp-files-standard -n NEWNS` Completed (`wait-for.sh` exit 0), Deployment 1/1, PVC Bound (50Gi, ANF minimum). `md5sum` of both files on AKS matched the source, and the marker file was present. The restored files kept their original mtimes. `--destination-app-name` was not needed: the Application was created in the new namespace.
- **After an in-place restore the next backup starts a new chain.** Seen twice. The in-place restore deletes and recreates the PVC object (new `metadata.uid`, age reset to seconds; the backing volume name stayed the same in the second run). The repository path ends in the PVC UID (`.../alpinedata_<PVC uid>`), so the next backup went into a new path and `backup-chains.sh` showed it as `full (baseline)`; only the backup after that is incremental. Plan the schedule's full-backup rule with this in mind.

## Schedule behavior (live test 2026-12-14, standalone 26.10.0, app `pu-alpine` copied to namespace `pu-alpine-sched`)
- **Time zone is UTC.** A Daily schedule with `--hour 9 --minute 35` created its backup and snapshot at `09:35:00Z` (cluster pods, `date -u`; Berlin was UTC+1).
- **Full-backup rule works.** `--full-backup-rule Monday` (created on a Monday, after a baseline on-demand backup existed) produced a `full` backup in a new repository `kopia_YYYYMMDD_HHMMSS/...` at the first firing. Scheduled snapshots got reclaim policy `Delete`, scheduled backups `Retain`. A non-matching weekday was not tested here.
- **Names:** scheduled objects are `<granularity>-<hash>-<UTC timestamp>`: `daily-...` for Daily, `custom-...` for a Custom schedule. The hash is the same for all objects of one schedule; the label `created-by-trident-protect-schedule-uid` holds the schedule UID, and the owner reference is the Application, not the Schedule.
- **Custom recurrence rule accepted:** `--granularity custom --recurrence-rule $'DTSTART:20261214T094000Z\nRRULE:FREQ=MINUTELY;INTERVAL=5'` was admitted and fired exactly on the 5-minute grid (backups take about 2 minutes). `--run-immediately` on that Custom schedule produced no extra off-grid backup (seen with Daily on 2026-12-11).
- **Retention prunes Retain backups too.** With retention 1/1 the older scheduled backups and snapshots were removed as newer ones completed, and `get appvaultcontent` no longer listed the pruned backups although their reclaim policy was `Retain`. On-demand backups and other schedules' backups were kept. Not checked: whether the Kopia data blocks were freed in the bucket.
- **In-place restore with enabled schedules:** `backupinplacerestore` from an on-demand backup set `spec.enabled=false` on all schedules of the application at the start (10:09:22Z) and back to `true` about a minute later (10:10:23Z), automatically. A schedule fire that fell into that window (10:10) was skipped, not made up. The restore wiped the file created after the backup. A schedule paused by hand with `set-schedule-enabled.sh --enabled false` before a second in-place restore stayed paused afterwards, while the schedule that had been enabled was resumed (about 1 minute after the start): the restore resumes only the schedules that were enabled. `set-schedule-enabled.sh --enabled true` and `--enabled false` both worked live (patch applied, `get schedule` ENABLED column changed).

## Labels and several namespaces (live test 2026-12-14, standalone 26.10.0; fixture `02-applications/templates/test-app-labels-multi-ns.yaml`)
- Two namespaces, three Deployments and PVCs labelled `app=` and `tier=`, one unlabelled ConfigMap. `create application pu-ml --namespaces "pu-ml-a,pu-ml-b"` (CR in `pu-ml-a`): Ready. Snapshot and Kopia backup completed; the snapshot holds one volume snapshot per PVC in both namespaces (`.status.volumeSnapshots[].namespace`).
- `create snapshotrestore ... --namespace-mapping pu-ml-a:pu-ml-a-r,pu-ml-b:pu-ml-b-r -n pu-ml-a-r` (several mappings comma-separated, CR in the first destination namespace) and the same for `create backuprestore --backup pu-ml-a/pu-ml-bkp1 ...`: Completed; both namespaces and their Applications were created, labels and volume contents were intact.
- Label selectors per namespace work: `--namespaces "pu-ml-a(app=web)"` captured only the web PVC, and restoring that snapshot gave only the web Deployment and its PVC (no `db`, no unlabelled ConfigMap). `"pu-ml-a(app=web),pu-ml-b(app=cache)"` gave one PVC per namespace. `"pu-ml-a(app=web,tier=front)"` puts both labels into one `matchLabels` (AND).
- **A selector that matches nothing is not an error:** `"pu-ml-a(app=web,tier=back)"` gave an Application that is `Ready` and a snapshot that is `Completed` with no volume snapshots. Always check what a snapshot holds.
- Not tested: backups of a label-selected application, `matchExpressions`, cluster-scoped resources by label.

## Resource filters on restores (live test 2026-12-14, standalone 26.10.0, app `pu-ml` over two namespaces)
- `create snapshotrestore ... --resource-filter-include '[{"Group":"apps","Kind":"Deployment","Version":"v1","Namespaces":["pu-ml-a"],"LabelSelectors":["app=db"]},{"Kind":"PersistentVolumeClaim","Version":"v1","Namespaces":["pu-ml-a"],"LabelSelectors":["app=db"]}]'`: Completed; the destination namespace held only the `db` Deployment and its PVC (no `web`, no unlabelled ConfigMap). The CLI writes `resourceFilter.resourceSelectionCriteria: Include` with `resourceMatchers` (`group`, `kind`, `version`, `namespaces`, `labelSelectors`). `Namespaces` in a matcher are the **source** namespaces. The second mapped namespace was still created (empty, apart from OpenShift's CA ConfigMaps) and the new Application lists both namespaces.
- `create backuprestore ... --resource-filter-exclude '[{"Group":"apps","Kind":"Deployment","Version":"v1","LabelSelectors":["app=web"]},{"Kind":"PersistentVolumeClaim","Version":"v1","LabelSelectors":["app=web"]}]'`: Completed; `web` and `webdata` were left out, everything else (`db`, `dbdata`, `plain-config`, and `cache` in the second namespace) came back. Exclude with `LabelSelectors` works on 26.10 (ASTRACTL-36521).
- Storage class mapping on the same backend (standalone 26.10.0): `create backuprestore ... --storageclass-mapping ontap-rtp-a800-nas:ontap-rtp-a800-nas-economy` of the two-namespace backup `pu-ml-bkp1` Completed; all three PVCs (1Gi, RWX) were Bound on `ontap-rtp-a800-nas-economy` (confirmed on PVC and PV `spec.storageClassName`), the data came along (`id.txt` of each volume matched the source). Snapshot restores into a qtree class are not supported, so use a backup restore.
- Not tested: filters in in-place restores, `matchExpressions`, filters combined with a storage class mapping.
- `--csr` takes `group/version/Kind`; the CLI does not validate the group. `storage.k8s.io/v1/PersistentVolume` is accepted in `--dry-run` although PersistentVolume is a core kind (use `v1/PersistentVolume`, untested), so such an entry would silently capture nothing.

## Planned live tests (not done yet)
- Execution hooks (pre/post snapshot and backup, `run-hook.sh`, `test-hook.sh`, `hook-results.sh`, `set-hook-enabled.sh`).
- Restore filters in in-place restores.
- Schedule: non-matching weekday of a full-backup rule gives an incremental backup, retention pruning of the Kopia data in the bucket, `--run-immediately` with Custom.

- `create snapshotrestore NAME --snapshot NS/SNAP --namespace-mapping a:b --destination-app-name b -n b` (standalone 26.10.0, same cluster and backend): Completed in about 30 s (`wait-for.sh` exit 0), Deployment 1/1, PVC Bound on `ontap-rtp-a800-nas`, a new Application (Ready) in the new namespace. Not shown: the content of `/data` (expected empty). `snapshotinplacerestore` not run.

- `create snapshotinplacerestore NAME --snapshot NS/SNAP -n APPNS` (standalone 26.10.0, throwaway copy, snapshot taken of that copy): Completed (`wait-for.sh --kind snapshotinplacerestore` exit 0), the pod was recreated (age 16 s), the marker file from snapshot time was back (original mtime) and the file created after the snapshot was gone. No namespace mapping; the preview showed the archive path of the application's own snapshot.

## Before relying on it

1. Run `check-env.sh --latest`, then try the full chain on a test namespace: Secret and AppVault, Application, on-demand snapshot, on-demand backup, restore into a new namespace, hook pair with `test-hook.sh`.
2. Record what worked or failed here, with the Trident Protect and `tridentctl-protect` versions.
