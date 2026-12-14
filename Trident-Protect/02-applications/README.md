# 02 Applications

An Application tells Trident Protect which resources belong together: namespaces (optionally selected by labels), cluster-scoped resources and filters. The CR goes in the application's namespace (`-n`).

```bash
cd ../00-prerequisites/scripts   # tp-run.sh previews by default; add --yes after the user confirmed
./tp-run.sh -- create application shop -n shop --namespaces shop
```

| Goal | Flags |
| --- | --- |
| whole namespace | `--namespaces shop` |
| several namespaces | `--namespaces "shop,shop-db"` (CR `-n` is one of them) |
| a labelled part of a namespace (two apps in one namespace) | `--namespaces "shop(app=db)"` and a second application with `shop(app=web)` |
| cluster-scoped resources | `--csr "storage.k8s.io/v1/StorageClass,rbac.authorization.k8s.io/v1/ClusterRole"` (all objects of those kinds), or `templates/cluster-scoped.yaml` to select them by label |
| leave things out | `--resource-filter-exclude '[{"Kind":"Secret","Version":"v1","Group":""}]'` |
| only some kinds | `--resource-filter-include '[{"Kind":"PersistentVolumeClaim","Version":"v1","Group":""}]'` |
| KubeVirt VMs | `--virtual-machines "ns(vm1,vm2)"` |

Several labels in one selector are ANDed (`"ns(app=web,tier=front)"` is one `matchLabels`). A selector that matches nothing is **not rejected**: the Application is `Ready` and snapshots complete with no volumes, so always check what a snapshot holds (`kubectl get snapshot NAME -n NS -o jsonpath='{range .status.volumeSnapshots[*]}{.namespace}{" "}{.name}{"\n"}{end}'`). A test fixture with two namespaces and labels is `templates/test-app-labels-multi-ns.yaml`.

Filter JSON fields: `Group`, `Version`, `Kind`, `Names`, `Namespaces`, `LabelSelectors`. Matchers are ORed, the fields of one matcher ANDed.

## KubeVirt VMs (OpenShift Virtualization, 26.06)
- Two mutually exclusive application modes (exactly one per Application):
  - VM-scoped: `--virtual-machines "pu-vm1(pu-vm1),pu-vm2(pu-vm2)"` (`ns(vm1,vm2)`, several namespaces possible) gives `includedVirtualMachines`. The app may live in one namespace (`-n`) while covering VMs in several.
  - Namespace-based: `--namespaces "pu-vm1(protect=true),pu-vm2(protect=true)"` (quote the parentheses). Only the VirtualMachine CR needs the label; DataVolumes, PVCs, Secrets and ConfigMaps are collected automatically. Labeling another VM later includes it in the next snapshot.
- Dependent VM resources are collected automatically. Filesystems are frozen and unfrozen around snapshots (`status.vmSnapshotProgress`).
- Single-VM restore: `create snapshotrestore --virtual-machines "pu-vm1(pu-vm1)" --namespace-mapping pu-vm1:pu-vm1-restore --snapshot NS/NAME -n pu-vm1-restore` (add `--skip-application-creation` for a test restore). The CR gets `includedVirtualMachines`. Tested: snapshotrestore (VM running in the new namespace in about 85 s). Backup restores and in-place restores are untested.
- Dynamic VM selection: use namespace + label selector. With `resourceFilter` on Trident Protect before 26.10 the snapshot also froze the unlabeled VM (ASTRACTL-37956, fixed in 26.10).
- To see which VMs a snapshot or backup holds you need the Snapshot/Backup CR (`.status.vmSnapshotProgress`, `.status.volumeSnapshots`); `get appvaultcontent` does not list VMs.
- Demo results from 26.06, not run by us.

## Selective backups

Backups and snapshots have no filter options. To back up only part of a namespace, **define an application that contains only that part** and back that application up. Several applications over one namespace are fine.

| Goal | Application |
| --- | --- |
| only objects with a label | `create application web1-nopvc --namespaces 'web1(app=web)' -n web1` (quote the parentheses; the PVC in the demo had no `app=web` label, so it was left out) |
| everything except volumes | `--resource-filter-exclude '[{"Kind":"PersistentVolumeClaim","Version":"v1"},{"Kind":"PersistentVolume","Version":"v1"},{"Kind":"VolumeSnapshotClass","Version":"v1"}]'` or `templates/no-volumes.yaml` |
| only volumes (PVC-only) | `--resource-filter-include '[{"Kind":"PersistentVolumeClaim","Version":"v1"},{"Kind":"PersistentVolume","Version":"v1"},{"Kind":"VolumeSnapshotClass","Version":"v1"}]'`; with Trident Protect 26.10 or later the PVC matcher alone is enough (ASTRACTL-36894) |
| everything except what has a label, for example `backup=no` | `templates/match-expressions.yaml` (`matchExpressions` NotIn). On 25.06 an Exclude filter with `LabelSelectors` excluded all PVCs (ASTRACTL-36521, now fixed); `matchExpressions` NotIn works on every release |
| everything except some kinds or names | `--resource-filter-exclude '[{"Kind":"Secret","Version":"v1"}]'` |

`Group` can be left out for core kinds (`"Kind":"Secret","Version":"v1"`). **After creating a selective application, check the result**: take a test snapshot or backup and look at what it contains (`kubectl get application NAME -n NS -o yaml` for the spec; restore it into a scratch namespace and `kubectl get all,pvc,secrets` there), because a wrong filter silently leaves data out. Check the Trident Protect version first (`tridentctl-protect get all` or the controller image tag) for the fixes above.

`templates/` has YAML for what the CLI doesn't take (`kubectl create --dry-run=server -f FILE`, then `kubectl create -f FILE`): `multi-namespace`, `two-apps-one-namespace`, `cluster-scoped`, `exclude-secrets`, `no-volumes`, `pvc-only`, `match-expressions` (`matchExpressions` selectors; the workaround for the 25.06 exclude bug). Edit names and namespaces first.

Inspect: `tridentctl-protect get application -A`. Delete: `tp-run.sh -- delete application NAME -n NS` after checking that no snapshot, backup or schedule references it.
