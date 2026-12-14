# Hook scripts in this repository

The scripts are examples from the Verda repository, written for specific application versions. NetApp supports the hook framework, not these scripts. Read each application's README for the actions it covers, what its quiesce does (instance-wide locks, for example) and its prerequisites, and test it with `test-hook.sh` before use.

Paths are relative to the repository root. "Arguments" is what the script expects as arguments, which you pass with `--arg` to `tridentctl-protect create exechook`. For a script that takes `pre` and `post`, create two hooks (stage `pre` with `--arg pre`, stage `post` with `--arg post`).

| Folder | Script | Arguments | Tested with (per its README) |
| --- | --- | --- | --- |
| `Cassandra` | `cassandra-snap-hooks.sh` | `[pre\|post]` | Cassandra 4.0.4 |
| `Elasticsearch` | `elasticsearch-snap-restore-hooks.bash` | `[pre\|post\|postrestore]` | Elasticsearch 8.6.2 |
| `MariaDB` | `mariadb_POSIX.sh` | `{pre\|post} <user> <password> [host] [port]` | MariaDB 11.4, 12.2, Trident Protect 26.02 |
| `MongoDB` | `mongodb-hooks.sh` | `[pre\|post]` | MongoDB 5.0.8 |
| `MySQL` | `mysql.sh` (bash), `mysql_POSIX.sh` (POSIX sh) | `{quiesce\|unfreeze} <user> <password> [host] [port]` | MySQL 8.4, Trident Protect 26.02 |
| `PostgreSQL` | `postgresql.sh` | `[pre\|post]` | PostgreSQL 16 (sclorg image, Secret-backed env), Trident Protect 26.10; snapshot pre/post live-tested; backup pre/post run after the backup's internal snapshot and hold the quiesce during the upload, so they do not give a consistent backup (use snapshot hooks, which also run for a backup's internal snapshot). Needs the `POSTGRES_*` variables in the container and a superuser. Fixed 2026-12-14: post no longer crashes the server when the postmaster is PID 1 and no longer calls `pg_backup_stop()` (PostgreSQL 15+ ends the backup with the session); pre now waits until the lock session exists (`wait_for_sleeper` condition was inverted). |
| `Redis` | `redis-hook.sh` | `[pre\|post]` | Redis 7.0.10 |
| `SQLServer2022` | `sqlserver2022-snap-restore-hooks.sh` | `[pre\|post\|postrestore]` | SQL Server 2022 |
| `YugabyteDB` | `yugabyte-hooks.sh` | `pre <master-addresses> <db-name>` or `post <master-addresses> <yugabyte-snapshot-UUID>` | YugabyteDB 2.17 |
| `Post-restore-scale` | `post-restore-scale.sh` (+ `scale-infra.yaml`) | `<deployment>=<replicas> ...` | post-restore only; needs the helper deployment from `scale-infra.yaml` |
| `URL-Rewrite` | `url-rewrite.sh` (+ `rewrite-infra.yaml`) | `[regionA, regionB]` | post-restore only; needs the helper deployment from `rewrite-infra.yaml` |
| `Kafka` | (guidance only, no script) | | |

The `script-templates/` folder has `success_sample*.sh`, `failure_sample_*.sh` and `failure_then_success_sample.sh` as starting points for your own hooks, including one that takes `[pre|post]`.

Several of these scripts were written for Astra Control and use the older stage words. Check the script's usage text: a script that needs `quiesce`/`unfreeze` is called with `--pre-arg quiesce --post-arg unfreeze`, one that needs `pre`/`post` with `--stage-arg`.

New resource transformations in Trident Protect can replace the post-restore helper hooks (URL-Rewrite, Post-restore-scale) for changing settings after a restore.
