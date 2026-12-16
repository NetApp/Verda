#!/usr/bin/env bash
# backup-chains.sh - show which backups are full and which are incremental, and which share a repository.
#
# Usage:  ./backup-chains.sh -n NAMESPACE [--app APP] [--context C]
#         ./backup-chains.sh -A [--app APP] [--context C]
#
# tridentctl-protect get backup does not show this. Backups that use the same repository
# path form a chain: the first backup in a repository is the full baseline, the later ones
# are incremental and depend on that repository. A full backup (--full-backup, or a
# schedule's --full-backup-rule) starts a new repository. Columns: NAME, APP, CREATED, STATE,
# TYPE (full = annotated full backup, full (baseline) = first backup in its repository,
# incremental), REPOSITORY (each volume's repositoryPath without the leading <app>_<uid>
# folder, for example kopia/pu-alpine/alpinedata_<uid> or kopia_20261211_120317/pu-alpine/...;
# several volumes are comma separated) and REPO-TS (status.latestRepositoryTimestamp).
# Confirmed on 26.10: the first repository folder is plain "kopia" (REPO-TS "default"); a full
# backup starts a new folder kopia_YYYYMMDD_HHMMSS and sets REPO-TS to that timestamp. Later
# incrementals follow the newest repository path.
#
# Backups made with the CBS data mover (NetApp Backup and Recovery, Console-connected clusters)
# carry no repository information in the CR: TYPE shows "CBS (no chain info)" for them. Chains are
# a Kopia/Restic concept; whether a CBS restore needs earlier backups is not visible here.
#
# Read-only. Never delete repositories by hand in the bucket: every backup of the chain
# needs its repository, and restores of them fail without it.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

NS="" ALLNS=0 APP=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    -A|--all-namespaces) ALLNS=1; shift ;;
    --app) need_value "$1" "${2-}"; APP=$2; shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq
[ "$ALLNS" = 1 ] || [ -n "$NS" ] || die "give -n NAMESPACE or -A"
if [ "$ALLNS" = 1 ]; then json=$(kc get "$(qual backups)" -A -o json); else json=$(kc get "$(qual backups)" -n "$NS" -o json); fi

# Per repository path the oldest backup is the baseline; later ones are incremental.
printf '%s' "$json" | jq -r --arg app "$APP" '
  [.items[] | select($app == "" or .spec.applicationRef == $app)
   | {ns:.metadata.namespace, name:.metadata.name, app:(.spec.applicationRef // "-"), created:(.metadata.creationTimestamp // ""),
      state:(.status.state // "-"), dm:(.spec.dataMover // ""), ann:(.metadata.annotations["protect.trident.netapp.io/full-backup"] // ""),
      paths:([.status.progress.volumeBackups[]?.repositoryPath // empty]), ts:(.status.latestRepositoryTimestamp // "-")}]
  | sort_by(.created) as $all
  | ($all | map(. as $b | $b.paths[] | {p:., n:$b.name}) | group_by(.p) | map({key:.[0].p, value:.[0].n}) | from_entries) as $first
  | $all[]
  | . as $b
  | (if $b.dm == "CBS" then "CBS (no chain info)"
     elif $b.ann == "true" then "full"
     elif ($b.paths | length) > 0 and ($b.paths | all(. as $x | $first[$x] == $b.name)) then "full (baseline)"
     elif ($b.paths | length) == 0 then "unknown"
     else "incremental" end) as $t
  | [$b.ns, $b.name, $b.app, $b.created, $b.state, $t, ($b.paths | map(split("/") | .[1:] | map(select(. != "")) | join("/") | if . == "" then "?" else . end) | join(",")), $b.ts] | @tsv' \
  | { printf 'NAMESPACE\tNAME\tAPP\tCREATED\tSTATE\tTYPE\tREPOSITORY\tREPO-TS\n'; cat; } | tp_table
