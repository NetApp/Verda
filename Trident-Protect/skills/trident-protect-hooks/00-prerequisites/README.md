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

Standalone uninstall (never scripted; ask the user first):
1. Delete the Snapshots, Backups, Applications and AppVaults with `tp-run.sh -- delete ...` (preview, then `--yes`) while the controller still runs, so their finalizers clear. Delete Snapshots before AppVaults.
2. `helm uninstall -n trident-protect trident-protect`, then `kubectl delete ns trident-protect` (removes the AppVault Secrets too).
3. A Console-managed cluster also needs the cluster removed in Backup and Recovery.

