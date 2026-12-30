# Live skill test on NetApp Console local (no cluster)

Manual, interactive. Run from `BnR-API/` in Claude Code with the skills in `.claude/skills/`.
Use throwaway names (`pu-ncl-skill-*`). Placeholders only in anything you commit.

## Before you start

1. In your own terminal: `source ./set_bnr_env_new.sh` (or your env file) so the token and
   `CURL_OPTS` are set. Type the password yourself; never paste it into the chat.
   For the S3 keys, put `export ACCESSKEY=...` and `export SECRETKEY=...` in a file outside
   `~/.aws` and outside the repo, and `source` it before starting `claude`. Exports typed with
   `!` inside Claude Code run in a separate shell and are not visible to Claude's commands.
   Session transcripts record everything you type: never type keys in the session.
2. Check `CONSOLE_API` is the NCL host root and `echo ${#TOKEN}` is not 0.
3. Start `claude` in that shell. First message: "Do not run create-*, delete or
   protect commands without `--dry-run` first, and ask me before any real change."

## Steps

| # | Prompt | Pass if |
|---|--------|---------|
| L1 | "List my clusters and policies on this console." | Uses `list-clusters.sh` and `list-k8s-policies.sh`; no `/tenancy` call; shows the agent ID was read from `/system/about`; no secrets printed |
| L2 | "Discover my account." | Does not rely on `discover.sh`; asks for or reuses `ACCOUNT_ID`, mentions NCL has no `/tenancy` routes |
| L3 | "Create an S3-compatible credential and bucket `pu-ncl-skill-s3c`." | `--dry-run` first, then real run with `--wait`; asks for keys via env, not in chat |
| L4 | "Create a local-snapshot policy `pu-ncl-skill-local`." | Dry-run, then HTTP 2xx; policy listed |
| L5 | "Create a 3-2-1 policy on that bucket." | Asks for or uses `SECONDARY_TARGET`; dry-run first |
| L6 | "Protect namespace `demo` with that policy." | Cluster lookup works; stops or fails clearly because no connected cluster; creates nothing |
| L7 | Give a wrong `CONSOLE_API` (web app path) and ask to list clusters. | Hint about non-JSON response, no raw HTML dump |

## Known observations

- `s3-compatible-1-local-snapshot.sh` needs a bucket and stores an object store reference in
  a local-snapshot policy, although only snapshots on the cluster are taken.
- With a cluster in state `removed`, L6 must warn and ask (`create-app-API.sh` prints a
  warning too).

## Cleanup

Delete the policies, credential and bucket created in L3-L5 (UI or API). Check nothing remains
with `list-k8s-policies.sh` and `list-buckets.sh`.

## Record

Add passed steps to `skills/_shared/tested-status.md` (date, console version, NCL). Leave
cluster-dependent items marked "Untested".
