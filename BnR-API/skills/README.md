# AI skills for Backup and Recovery for Kubernetes

> **Experimental.** These skills are still experimental. They drive scripts that create and delete real cloud resources. Use a test account or non-production resources first, review every dry run, and see `_shared/tested-status.md` for what has been verified.

> **NetApp Console local:** The skills describe how to use the scripts there (see the NetApp Console local section in `_shared/conventions.md`), but the skills themselves have **not been run against NetApp Console local** yet. The scripts were tested there on 2026-12-18 (sign-in, listing, S3-compatible credential and bucket, and policies for ONTAP S3, StorageGRID and S3-compatible); see `_shared/tested-status.md`. Azure, AWS and creating applications on NetApp Console local are untested. Using them there might require changes, for example to the API endpoint, the authentication flow or the available API calls.

Three skills built on the scripts and docs of the numbered BnR-API sections:

| Skill | Covers |
| --- | --- |
| `bnr-k8s-setup` | Sections 00-05: authentication, discovery, credentials, backup targets, ONTAP on the canvas, cluster onboarding |
| `bnr-k8s-policies` | Section 06: list, create and delete protection policies |
| `bnr-k8s-protect` | Section 07 and annotations: create/protect applications, verify, unprotect |

## Layout

```
skills/
  _shared/          conventions.md, tested-status.md (source of truth)
  sync.sh           copies scripts and docs into the skill folders
  package.sh        runs sync.sh, checks the skills and builds the .skill files
  bnr-k8s-*/        SKILL.md (hand-written) + generated copies
```

Inside each skill folder the layout mirrors BnR-API (`lib/`, `00-authentication/`, `06-protection-policies/scripts/`, ...), so the scripts find `lib/bnr-common.sh` the same way as in the repository. `references/` holds copies of `_shared/`.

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

The skills create real cloud resources. They follow the protocol in `_shared/conventions.md`: look up, dry run, explicit yes, run, verify. They were not evaluated against the live API with automated runs.
