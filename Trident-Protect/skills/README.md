# AI skills for NetApp Trident Protect

> **Experimental.** These skills drive the `tridentctl-protect` CLI and helper scripts that create and delete real resources on a Kubernetes cluster and in object storage, and can replace running applications (in-place restores) or run commands in containers (execution hooks). **They have not been run against a live cluster yet**; see `_shared/tested-status.md`. Use a test namespace and test bucket first, and review every dry run.

Five skills built on the `tridentctl-protect` CLI, a few helper scripts and the docs of the numbered Trident-Protect sections:

| Skill | Covers |
| --- | --- |
| `trident-protect-setup` | Sections 00-02: environment and CLI check, AppVault Secrets and AppVaults (AWS, Azure, GCP, generic S3, ONTAP S3, StorageGRID), applications (single or multiple namespaces, labels, cluster-scoped resources, filters) |
| `trident-protect-backup` | Sections 03-04: on-demand snapshots and backups, schedules (hourly to custom, snapshot-only or backup), list, delete, pause |
| `trident-protect-restore` | Section 05: restores from backups and snapshots, new namespace, in place, other cluster, partial restores with resource filters, namespace and storage class mapping |
| `trident-protect-replication` | Section 07: SnapMirror replication (AppMirrorRelationship) between two clusters: create, monitor, failover, resync, reverse resync, planned switch, failback (`create amr` plus kubectl scripts for promote and resync, which the CLI lacks; stub-tested only) |
| `trident-protect-hooks` | Section 06: execution hooks (pre/post snapshot and backup, post-restore), filters, tests on a pod, results, catalog of the hook scripts of this repository |

## Layout

```
skills/
  _shared/          conventions.md, tested-status.md, cli-reference.md, crd-cheatsheet.md (source of truth)
  sync.sh           copies scripts and docs into the skill folders
  package.sh        runs sync.sh, checks the skills and builds the .skill files
  trident-protect-*/   SKILL.md (hand-written) + generated copies
```

Inside each skill folder the layout mirrors Trident-Protect (`lib/`, `00-prerequisites/`, `05-restore/scripts/`, ...), so the scripts find `lib/tp-common.sh` the same way as in the repository. `references/` holds copies of `_shared/`. The hooks skill also carries `script-templates/` from the repository root.

## Requirements on the machine that runs the scripts

The **latest `tridentctl-protect`** in `PATH` ([releases](https://github.com/NetApp/tridentctl-protect/releases); the skills check the version with `check-env.sh --latest`), `bash`, `kubectl` with a context for the cluster and `jq`. When the shell Claude works in can't reach the cluster, the skills give you the commands to run yourself instead.

## Maintaining

Never edit the generated copies. Edit the numbered sections (or `_shared/`), then run:

```bash
./sync.sh
```

Only each `SKILL.md` is edited by hand. Update `_shared/tested-status.md` when test results change.

## Package and install

```bash
./package.sh              # sync, check, write ../../skill-packages/<skill>.skill
./package.sh -o DIR       # write the packages elsewhere
```

The packages are build output (zip files) and are written outside the repository by default. Add each `.skill` file in Claude (the app offers a "Save skill" button, or use the Skills settings). For Claude Code, unpack them into `~/.claude/skills/` (`unzip <skill>.skill -d ~/.claude/skills/`) or copy the skill folders there, then start a new session.

If you work in a cloud-synced folder such as OneDrive, `package.sh` stops when it finds duplicate "... 2" files or folders that the sync client created. Delete them as listed and run it again.

## Safety

The skills follow the protocol in `_shared/conventions.md`: look up, dry run, explicit yes, run, verify, report. Secrets stay in your shell environment, never in the chat.
