# 06 Execution hooks

An **execution hook** runs a shell script inside the application's containers before or after a snapshot, backup or restore. Typical use: flush and lock a database before the snapshot (`pre`), unlock it afterwards (`post`), or fix settings after a restore. This repository has ready-made scripts for popular applications ([hook-catalog.md](hook-catalog.md)) and templates in `script-templates/`.

| Action | Stages |
| --- | --- |
| Snapshot | Pre, Post |
| Backup | Pre, Post |
| Restore | Post only (there is no pre-restore hook) |
| Failover | Post only (SnapMirror replication only) |

Order for a backup that takes its own snapshot: pre-snapshot, snapshot, post-snapshot, pre-backup, backup, post-backup.

**Backup hooks are not a consistency tool.** Live test: the backup's internal snapshot was taken first, then the `backup` pre hook ran, the data was uploaded (the application stayed quiesced for the whole upload, about 2 minutes) and the post hook released it. The uploaded data comes from the snapshot taken before the quiesce. To get an application-consistent backup, use pre/post hooks with `--action snapshot`; use `--action backup` only for work that belongs around the transfer itself. Snapshot hooks do run for the internal snapshot of an on-demand backup (live test): the lock is held for the snapshot only (about 20 s), the upload runs unlocked, and the Backup status lists both snapshot hook runs. The order between several hooks of the same action and stage is neither guaranteed nor configurable.

## Rules to know

- The script must be an executable shell script (start with `#!/bin/sh` or similar), at most 96 KB. Many hooks can use the same script.
- **Hook failures are soft.** A failed hook records a warning (exit code, stdout and stderr in the operation's status), the snapshot, backup or restore still runs. Check `hook-results.sh`; do not rely on the state alone. A failed `post` hook can leave the application quiesced.
- Timeout: 25 minutes by default, minimum 1. A hook that exceeds it fails and the snapshot it belongs to times out. Keep hooks short, they usually degrade the application while running.
- Filters (`--match type:regex`, repeatable, up to 10, ANDed) pick the containers. Values are RE2 regular expressions; they cannot express exclusions. Types: `containerName`, `containerImage`, `podName`, `podLabel`, `namespaceName`. Without filters the hook matches every container of the application, so filter!
- Post-restore hooks wait up to 5 minutes for the pods to be ready, then run anyway.
- **Arguments are stored in plain text in the ExecHook CR.** Scripts that take a password argument (the MySQL and MariaDB hooks do) expose it to everyone who can read ExecHooks in that namespace. `--arg` also puts the value on your command line and in the shell history. Prefer scripts that read credentials from the container's environment or a mounted Secret.

**Test a hook script by hand first** with `test-hook.sh`. It runs the script on the live pod without a trace (a `sh -x` trace prints variables such as `PGPASSWORD`; `--trace` turns it on, use it only with test credentials and never paste the output). A fixture for the PostgreSQL hook is `templates/test-app-postgres.yaml`; the findings are in `skills/_shared/tested-status.md`.

## Commands

One hook = one action and one stage, so a pre/post pair is two hooks. `tp-run.sh` (in `00-prerequisites/scripts/`) previews first; add `--yes` to run.

```bash
cd scripts   # in the Verda repository: Trident-Protect/06-execution-hooks/scripts; the application scripts (MySQL/, PostgreSQL/, ...) are in the repository root, three levels up. The packaged skill does not contain them, so use the full path of your clone with --script and --source-file.

# 1. test the script on a live pod first (it really runs: pre quiesces, post undoes it)
./test-hook.sh --pod mysql-0 -n shop --script ../../../MySQL/mysql_POSIX.sh --dry-run -- quiesce root "$TESTPW"

# 2. a pre/post pair for snapshots from one script that takes [pre|post]
TP=../../00-prerequisites/scripts/tp-run.sh
$TP -- create exechook pg-snap-pre  --app shop -n shop --action snapshot --stage pre  \
    --source-file ../../../PostgreSQL/postgresql.sh --arg pre  --match containerName:postgres
$TP -- create exechook pg-snap-post --app shop -n shop --action snapshot --stage post \
    --source-file ../../../PostgreSQL/postgresql.sh --arg post --match containerName:postgres
#    (re-run each with --yes after the preview)

# the same script as backup hooks: --action backup and other names
# a post-restore hook with fixed arguments
$TP -- create exechook scale-after-restore --app shop -n shop --action restore --stage post \
    --source-file ../../../Post-restore-scale/post-restore-scale.sh --arg web=2 --arg worker=1 \
    --match containerName:alpine-astra-hook

tridentctl-protect get exechook -n shop
./set-hook-enabled.sh --name pg-snap-pre -n shop --enabled false
$TP -- delete exechook pg-snap-pre -n shop        # then --yes
```

Some scripts use other words than `pre` and `post` (for example `quiesce` / `unfreeze` in `mysql.sh`): pass those with `--arg`. See each application's README for its arguments and the actions it supports. `--timeout MINUTES` sets the timeout (default 25).

## Verify

1. `tridentctl-protect get exechook -n shop` shows the hooks enabled with the expected filters.
2. Take a snapshot or backup (03) and run `./hook-results.sh --kind snapshot --name <name> -n shop`. It prints hook messages, exit codes and warnings. `--events` adds the Kubernetes events.
3. After enabling hooks in production, check that the result is actually consistent: restore it into a temporary namespace (05) and test the application.

## Manual run

`run-hook.sh` creates the `ResourceBackup` and `ExecHooksRun` objects NetApp documents for running hooks by hand against an existing backup or snapshot (live-tested with the PostgreSQL snapshot hooks). Use it only on a test application first; hook scripts really run in the containers.

Run one stage at a time and look at the application in between: `--stage pre` leaves a quiesced database that stays quiesced until you run `--stage post`. The script waits for the ResourceBackup to be `Completed` before it creates the ExecHooksRun (otherwise the run finds no containers); `--wait 120` prints the ExecHooksRun when it is done, and its `Matching Containers` list must show your hook. Both CRs are named `hookrun-...` and stay in the namespace; delete the `exechooksruns` and `resourcebackups` objects named in the last line of the output when you are done.
