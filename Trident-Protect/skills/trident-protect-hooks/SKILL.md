---
name: trident-protect-hooks
description: Create and manage NetApp Trident Protect execution hooks with the tridentctl-protect CLI - turn a shell script into pre/post-snapshot, pre/post-backup or post-restore hooks (ExecHook CRs), with container filters, arguments and timeouts, test the script on a pod, run hooks manually, enable, disable, delete, and check hook results. Includes the catalog of ready-made hook scripts (MySQL, MariaDB, PostgreSQL, MongoDB, Cassandra, Redis, Elasticsearch, SQL Server, YugabyteDB, post-restore scale/URL rewrite) and script templates. Use this skill whenever the user wants application-consistent snapshots or backups, quiesce or freeze a database before a snapshot, run something after a restore, or mentions execution hook, ExecHook, exechooksrun, pre-snapshot, post-restore, hookSource, matching criteria, or the Verda hooks, even if they don't say "skill".
---

# Trident Protect: execution hooks

**Experimental, not yet tested on a live cluster.** Tell the user at the start. Hooks run commands inside the application's containers: a wrong hook can stop an application, a failed `post` hook can leave it quiesced.

Read `references/conventions.md` first; flags are in `references/cli-reference.md`. The ready-made scripts are in `06-execution-hooks/hook-catalog.md` and the templates in `script-templates/`.

## Scripts (run from their `scripts/` folder)

| Script | Use |
| --- | --- |
| `00-prerequisites/scripts/tp-run.sh [--yes] -- create exechook ...` | preview, then create or delete a hook |
| `06-execution-hooks/scripts/test-hook.sh` | run the hook script by hand on a pod (live!) |
| `06-execution-hooks/scripts/run-hook.sh` | run an application's hooks against an existing backup or snapshot (untested) |
| `06-execution-hooks/scripts/set-hook-enabled.sh` | enable or disable a hook |
| `06-execution-hooks/scripts/hook-results.sh` | what hooks did during an operation |

## Workflow

1. **Pick the script.** Look in `hook-catalog.md` for the user's application, else start from a template. Read the script before use; show the user what it does to the application (flush and lock, freeze, scale...).
2. **Define where it runs**: application (`tridentctl-protect get application -n NS`), action (`snapshot|backup|restore|failover`), the container(s) via `--match containerName:REGEX`, `podLabel:k=v` etc. (several `--match` allowed; RE2). A hook without `--match` runs in every container of the application: ask which one.
3. **Test the script on a pod first**: `test-hook.sh --pod POD -n NS --script FILE --dry-run`, then for real with the user's yes. Run `pre` and then `post`, in that order, and tell the user before you start: it executes on a live pod.
4. **Create the hooks.** One hook per stage: a pre/post pair is two commands, `NAME-pre` (`--stage pre`) and `NAME-post` (`--stage post`), with the same `--source-file` and the stage as an argument (`--arg pre` / `--arg post`) if the script expects it. `restore` and `failover` hooks are post only. `--timeout MINUTES` (default 25). Preview with `tp-run.sh -- create exechook NAME-pre --app APP -n APPNS --action snapshot --stage pre --source-file FILE --arg pre --match containerName:REGEX`, show it, get a yes, re-run with `--yes`; verify with `tridentctl-protect get exechook -n APPNS`. The script size limit is 96 KB.
5. **Use and check**: take a snapshot or backup (`trident-protect-backup`), then `hook-results.sh --kind snapshot|backup|... --name N -n NS`. Hook failures are soft: the operation can show Completed while the hook failed.
6. **Manage**: `set-hook-enabled.sh --name N -n NS --enabled false`; delete with `tp-run.sh -- delete exechook NAME -n NS`.

## Guardrails

- Arguments are plain text in the ExecHook CR and on the command line: never pass real passwords; prefer scripts that read credentials inside the container.
- Never run `test-hook.sh` or `run-hook.sh` on a production pod without the user's explicit yes. Don't leave an application quiesced: if a `pre` ran, make sure the `post` ran too.
- Report what you saw (hook output, state) and what you didn't verify.
