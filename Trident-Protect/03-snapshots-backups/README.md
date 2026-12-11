# 03 Snapshots and backups

Both need an Application and an AppVault. Create them in the **application's namespace** with an explicit name. `tp-run.sh` is in `00-prerequisites/scripts/`.

```bash
./tp-run.sh -- create snapshot snap-shop-1 --app shop --appvault my-vault -n shop            # preview
./tp-run.sh --yes -- create snapshot snap-shop-1 --app shop --appvault my-vault -n shop
./wait-for.sh --kind snapshot --name snap-shop-1 -n shop

./tp-run.sh --yes -- create backup bkp-shop-1 --app shop --appvault my-vault -n shop        # incremental
./tp-run.sh --yes -- create backup bkp-shop-full --app shop --appvault my-vault -n shop --full-backup
./tp-run.sh --yes -- create backup bkp-from-snap --app shop --appvault my-vault -n shop --snapshot snap-shop-1
./wait-for.sh --kind backup --name bkp-shop-1 -n shop --timeout 3600
```

Other flags: `--reclaim-policy Retain|Delete`, `--data-mover Kopia|Restic`, `--skip-unsupported-pvc`, `--cleanup-snapshot=false`, `--completion-timeout`, `--label`, `--annotation`.

List: `tridentctl-protect get snapshot|backup -n shop`. Archive path (needed for restores to another cluster): `kubectl get backups.protect.trident.netapp.io NAME -n shop -o jsonpath='{.status.appArchivePath}'`. Delete: `tp-run.sh -- delete snapshot|backup NAME -n shop`. With reclaim policy Retain the data in the bucket stays. Snapshots live on the same storage as the volumes: they are not a backup.
