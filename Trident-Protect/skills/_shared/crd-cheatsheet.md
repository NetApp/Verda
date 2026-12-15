# Trident Protect custom resources: cheat sheet

API group `protect.trident.netapp.io/v1`. Condensed from the NetApp documentation (see `tested-status.md` for what is unverified). Use it to answer questions and to write YAML the scripts don't cover. Check any field against the cluster with `kubectl explain <kind>.spec`.

| Kind | Lives in | Purpose |
| --- | --- | --- |
| `AppVault` | `trident-protect` | bucket definition, credentials by Secret reference |
| `Application` | app namespace | which namespaces/resources belong together |
| `Snapshot` | app namespace | on-demand snapshot |
| `Backup` | app namespace | on-demand backup |
| `Schedule` | app namespace | recurring snapshots and/or backups with retention |
| `BackupRestore`, `SnapshotRestore` | destination namespace | restore to a new namespace |
| `BackupInplaceRestore`, `SnapshotInplaceRestore` | app namespace | restore over the original |
| `ExecHook` | app namespace | script run around snapshot/backup/restore |
| `ExecHooksRun`, `ResourceBackup` | app namespace | manual hook run |
| `AppMirrorRelationship` | | SnapMirror replication, on the destination cluster (`07-replication`; create with `tridentctl-protect create amr`, promote/resync with `tridentctl-protect patch amr --desired-state`). Spec: `desiredState` Established\|Promoted, `sourceAppVaultRef`, `destinationAppVaultRef`, `sourceApplicationName`, `sourceApplicationUID`, `namespaceMapping[{source,destination}]`, `storageClassName` or `storageClassMapping`, `recurrenceRule`, `promotedSnapshot`; annotation `protect.trident.netapp.io/allow-promotion-with-older-snapshots: "true"`. Also `ShutdownSnapshot` (`appVaultRef`, `applicationRef`) |

## AppVault

`spec.providerType`: `AWS` `Azure` `GCP` `GenericS3` `OntapS3` `StorageGridS3`. `spec.providerConfig.s3|azure|gcp` (`bucketName`, `endpoint`, `proxyURL`, `skipCertValidation`, `secure`, `rootCA`, `useIAM`; Azure `accountName`; GCP `projectID`). `spec.providerCredentials.<key>.valueFromSecret.{name,key}` with keys `accessKeyID`, `secretAccessKey`, `sessionToken` (S3), `accountKey` (Azure), `credentials` (GCP). `spec.dataMoverPasswordSecretRef` names a Secret with `KOPIA_PASSWORD` and `RESTIC_PASSWORD`. CLI: `tridentctl-protect create appvault <AWS|Azure|GCP|GenericS3|OntapS3|StorageGridS3> NAME -b BUCKET [-e ENDPOINT] [-a ACCOUNT (Azure)] [-p PROJECT (GCP)] -s SECRET [--vault-password-secret-ref R] -n trident-protect` (see `cli-reference.md`). List contents: `tridentctl-protect get appvaultcontent VAULT --app APP --show-resources backup|snapshot|all --show-paths`.

## Application

```yaml
spec:
  includedNamespaces:                 # required; the CR's own namespace must be listed
    - namespace: ns1
      labelSelector: {matchLabels: {app: x}}   # optional
  includedClusterScopedResources:     # optional
    - groupVersionKind: {group: rbac.authorization.k8s.io, kind: ClusterRole, version: v1}
      labelSelector: {matchLabels: {app: x}}
  resourceFilter:                     # optional, applied before the label selectors
    resourceSelectionCriteria: Include | Exclude
    resourceMatchers:                 # ORed; fields inside a matcher ANDed
      - {group: , kind: , version: , names: [], namespaces: [], labelSelectors: ["k=v"]}
```
CLI: `tridentctl-protect create app NAME --namespaces a,b --csr <cluster-scoped> --resource-filter-include '<json>' -n NS`. Annotation `protect.trident.netapp.io/skip-vm-freeze`: KubeVirt only. `spec.includedVirtualMachines`: VM-scoped applications.

## Snapshot, Backup, Schedule

- `Snapshot.spec`: `applicationRef`, `appVaultRef`, `reclaimPolicy` (`Retain` default | `Delete`).
- `Backup.spec`: `applicationRef`, `appVaultRef`, `dataMover` (`Kopia` default | `Restic`), `reclaimPolicy`, `snapshotRef`. Annotation `protect.trident.netapp.io/full-backup: "true"` for a full backup.
- `Schedule.spec`: `applicationRef`, `appVaultRef`, `dataMover`, `granularity` (`Hourly|Daily|Weekly|Monthly|Custom`), `minute` `hour` `dayOfWeek` (0-7) `dayOfMonth` (1-31) as strings, `recurrenceRule` (custom), `backupRetention`, `snapshotRetention` (strings; `"0"` = none), `backupReclaimPolicy` (Retain default), `snapshotReclaimPolicy` (Delete default), `runImmediately`, `enabled`. Annotation `protect.trident.netapp.io/full-backup-rule: Always|Monday,Thursday` (daily only). Snapshot-only: `backupRetention: "0"`.
- Timeout annotations (all kinds): `snapshot-completion-timeout` 60m, `volume-snapshots-ready-to-use-timeout` 30m, `volume-snapshots-created-timeout` 5m, `pvc-bind-timeout-sec` 1200 (prefix `protect.trident.netapp.io/`).
- CLI: `tridentctl-protect create snapshot|backup|schedule NAME --appvault V --app A [--data-mover ...] [--full-backup] [schedule flags: --granularity --hour --minute --day-of-week --day-of-month --backup-retention --snapshot-retention --backup-reclaim-policy --snapshot-reclaim-policy --recurrence-rule --full-backup-rule --run-immediately] -n NS`.

## Restores

Common spec: `appVaultRef`, `appArchivePath` (from `.status.appArchivePath` of the Backup/Snapshot, or `get appvaultcontent --show-paths`), optional `resourceFilter`. New-namespace kinds add `namespaceMapping: [{source, destination}]`, `destinationApplicationName`, `storageClassMapping` (same backend only). In-place kinds restore into the original namespace, pause enabled schedules, cancel running operations. Annotation `protect.trident.netapp.io/max-parallel-restore-jobs`. CLI: `tridentctl-protect create backuprestore|backupinplacerestore|snapshotrestore|snapshotinplacerestore NAME --backup|--snapshot NS/NAME [--namespace-map a:b,c:d] [--destination-app-name X] -n NS`.

## ExecHook

```yaml
spec:
  applicationRef: app
  stage: Pre | Post
  action: Snapshot | Backup | Restore | Failover   # restore, failover: Post only
  enabled: true
  hookSource: <base64 of the script>               # shell script, max 96 KB
  timeout: 25                                       # minutes, min 1
  arguments: ["pre", "arg2"]
  matchingCriteria:                                 # up to 10, ANDed, RE2 regex values
    - {type: containerName | containerImage | podName | podLabel | namespaceName, value: "..."}
```
CLI: `tridentctl-protect create exechook NAME --action snapshot|backup|restore|failover --app A --stage pre|post --source-file script.sh -n NS`.
