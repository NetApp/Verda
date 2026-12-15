# 00 Prerequisites

Helper scripts used by every other section. Run them from `00-prerequisites/scripts/`.

| Script | Purpose |
| --- | --- |
| `install-protect.sh --cluster-name N [--version V] [--yes]` | install or upgrade standalone Trident Protect with Helm: shows the plan and `helm --dry-run` first, installs only with `--yes`; refuses Console-managed clusters |
| `check-env.sh [--latest] [--context C]` | read-only: kubectl, jq, `tridentctl-protect` (version; `--latest` compares it with the newest GitHub release), kubectl context, CRDs, controller, AppVaults, StorageClasses, VolumeSnapshotClasses |
| `tp-run.sh [--yes] -- <create\|delete\|get> ...` | previews a `tridentctl-protect create` (`--dry-run --output yaml`) or `delete` (`--dry-run`); runs it only with `--yes`. `get` runs directly |
| `wait-for.sh --kind K --name N [-n NS] [--timeout S]` | polls `.status.state` until `Completed` (`Available` for AppVaults); exit 0 success, 1 failed, 2 timeout |

```bash
./check-env.sh --latest
./tp-run.sh -- create snapshot snap1 --app myapp --appvault my-vault -n myapp-ns          # preview
./tp-run.sh --yes -- create snapshot snap1 --app myapp --appvault my-vault -n myapp-ns    # run
./wait-for.sh --kind snapshot --name snap1 -n myapp-ns
```

Install `tridentctl-protect` by downloading the binary for your platform from https://github.com/NetApp/tridentctl-protect/releases, `chmod +x`, and putting it in `PATH` (for example `~/bin`).

## Installing Trident Protect

Needs `helm`, a cluster with a CSI snapshot controller and Trident. `./install-protect.sh --cluster-name NAME --context CTX` previews (chart version, app version, `helm --dry-run`); the same command with `--yes` installs. Then run `check-env.sh`. Don't use it on a cluster managed by NetApp Backup and Recovery: that release uses a Console chart (`...-console`) with `cbs` values, and replacing it removes the Console link.

Standalone uninstall (never scripted; ask the user first). Live-tested on 26.10.0; the order matters because the controller clears the finalizers:
1. While the controller still runs, delete everything it manages, each with a preview first: Schedules, Backups, Snapshots, Applications, then AppVaults (`tp-run.sh -- delete ...`, then `--yes`). Backups with reclaim policy `Retain` keep their data in the bucket; `kubectl patch backup NAME --type merge -p '{"spec":{"reclaimPolicy":"Delete"}}'` is accepted (check with `--dry-run=server`) and makes the delete remove the data. Data of backups whose CR is already gone stays in the bucket as orphans; only a direct delete in the bucket (for example `aws s3 rm --recursive --dryrun` first) removes it. Never use `--remove-finalizers` or `--all`.
2. List every remaining Trident Protect object: `for r in $(kubectl api-resources --api-group=protect.trident.netapp.io -o name); do kubectl get $r -A --no-headers 2>/dev/null | sed "s/^/$r: /"; done`. Expect an `autosupportbundleschedule`, an `autosupportbundle` and `pvcerase` objects in `trident-protect`; delete them by name (dry run first) while the controller runs, otherwise the namespace can hang in `Terminating`.
3. `helm uninstall -n trident-protect trident-protect` (a `--dry-run` first lists what the release keeps), then `kubectl delete ns trident-protect` (removes the AppVault Secrets too).
4. Check for leftovers: `helm uninstall` does not remove the validating webhook configuration `trident-protect-validating-webhook-configurations` (19 webhooks, `failurePolicy: Fail`, service gone; ASTRACTL-38721): delete it by name. The CRDs are listed as "kept due to the resource policy"; check `kubectl get crd | grep protect.trident` and delete what remains. Also check cluster roles, PVs and volume snapshot contents.
3. A Console-managed cluster also needs the cluster removed in Backup and Recovery.

