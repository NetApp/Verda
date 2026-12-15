#!/usr/bin/env bash
# amr-create.sh - create an AppMirrorRelationship (SnapMirror replication) on the DESTINATION cluster.
#
# Usage (new relationship):
#   ./amr-create.sh --name NAME -n DEST_NS --source-appvault V --dest-appvault V --source-app APP \
#       (--source-app-uid UID | --source-context CTX [--source-ns NS]) \
#       (--every-minutes N | --recurrence-rule RULE) \
#       [--namespace-mapping SRC:DST[,SRC:DST...]] \
#       [--storage-class SC | --storageclass-mapping SRC:DST[,SRC:DST...]] \
#       [--allow-older-snapshots] [--annotation K=V]... [--ns-label K=V]... [--ns-annotation K=V]... \
#       [--context C] [--yes] [--dry-run]
# Usage (reverse resync: build the swapped relationship from an existing one):
#   ./amr-create.sh --name NAME --reverse-of AMR --reverse-context CTX --reverse-ns NS \
#       [-n NS] [--source-app APP] [--storage-class SC | --storageclass-mapping ...] [--context C] [--yes]
#
# Runs 'tridentctl-protect create amr' (the CLI supports it). --context is the destination
# cluster, where the object is created. Without --yes the object is only printed (the CLI's
# --dry-run --output yaml: check recurrenceRule, namespaceMapping and the UID in it);
# the script's own --dry-run also skips the checks on the cluster(s).
# --allow-older-snapshots sets the annotation protect.trident.netapp.io/allow-promotion-with-older-snapshots
# at creation (data loss on such a failover, see amr-promote.sh); --annotation, --ns-label and
# --ns-annotation are passed to the CLI (labels/annotations for the new namespaces).
# The destination namespace(s), both AppVaults (same bucket and credentials on both
# clusters) must exist on the destination cluster, and the source needs a Custom schedule
# (snapshotRetention 2, backupRetention 0); this script checks that.
#
# --source-app-uid is the UID of the source Application CR; with --source-context the script
# reads it from the source cluster. Without --namespace-mapping the namespace is mapped to
# itself (-n). --storage-class applies to all volumes; --storageclass-mapping overrides it
# (a '*' source matches every class not listed). Neither: the destination default class.
#
# --reverse-of reads the existing AMR (on --reverse-context, namespace --reverse-ns) and
# swaps AppVaults, namespace mapping and storage class mapping; the Application on that
# cluster (found by itself if there is exactly one in the namespace, else --source-app)
# becomes the source. The storage class of the cluster you create it on cannot be derived:
# give --storage-class or --storageclass-mapping. UNTESTED on a live cluster.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

NAME="" NS="" SRC_VAULT="" DST_VAULT="" SRC_APP="" SRC_UID="" SRC_CTX="" SRC_NS=""
NSMAP="" EVERY="" RULE="" SC="" SCMAP="" ANNOT_OLD=0 REV="" REV_CTX="" REV_NS=""
ASSUME_YES=0 DRY_RUN=0
EXTRA=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --name) need_value "$1" "${2-}"; NAME=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    --source-appvault) need_value "$1" "${2-}"; SRC_VAULT=$2; shift 2 ;;
    --dest-appvault) need_value "$1" "${2-}"; DST_VAULT=$2; shift 2 ;;
    --source-app) need_value "$1" "${2-}"; SRC_APP=$2; shift 2 ;;
    --source-app-uid) need_value "$1" "${2-}"; SRC_UID=$2; shift 2 ;;
    --source-context) need_value "$1" "${2-}"; SRC_CTX=$2; shift 2 ;;
    --source-ns) need_value "$1" "${2-}"; SRC_NS=$2; shift 2 ;;
    --namespace-mapping) need_value "$1" "${2-}"; NSMAP=$2; shift 2 ;;
    --every-minutes) need_value "$1" "${2-}"; EVERY=$2; shift 2 ;;
    --recurrence-rule) need_value "$1" "${2-}"; RULE=$2; shift 2 ;;
    --storage-class) need_value "$1" "${2-}"; SC=$2; shift 2 ;;
    --storageclass-mapping) need_value "$1" "${2-}"; SCMAP=$2; shift 2 ;;
    --allow-older-snapshots) ANNOT_OLD=1; shift ;;
    --annotation) need_value "$1" "${2-}"; EXTRA+=(--annotation "$2"); shift 2 ;;
    --ns-label) need_value "$1" "${2-}"; EXTRA+=(--ns-label "$2"); shift 2 ;;
    --ns-annotation) need_value "$1" "${2-}"; EXTRA+=(--ns-annotation "$2"); shift 2 ;;
    --reverse-of) need_value "$1" "${2-}"; REV=$2; shift 2 ;;
    --reverse-context) need_value "$1" "${2-}"; REV_CTX=$2; shift 2 ;;
    --reverse-ns) need_value "$1" "${2-}"; REV_NS=$2; shift 2 ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
require_cmd kubectl jq tridentctl-protect
[ -n "$NAME" ] || die "--name is required"
check_name "--name" "$NAME"
[ -z "$SC" ] || [ -z "$SCMAP" ] || die "use --storage-class or --storageclass-mapping, not both (the mapping overrides the class)"

# ---- reverse mode: derive everything from the existing relationship on the other cluster
if [ -n "$REV" ]; then
  [ -n "$REV_CTX" ] && [ -n "$REV_NS" ] || die "--reverse-of needs --reverse-context and --reverse-ns"
  [ "$DRY_RUN" = 0 ] || die "--reverse-of reads the other cluster; it cannot be combined with --dry-run"
  old=$(kc_ctx "$REV_CTX" -n "$REV_NS" get "$(qual appmirrorrelationship)" "$REV" -o json) \
    || die "cannot read AppMirrorRelationship $REV in $REV_NS on context $REV_CTX"
  SRC_VAULT=$(printf '%s' "$old" | jq -r '.spec.destinationAppVaultRef')
  DST_VAULT=$(printf '%s' "$old" | jq -r '.spec.sourceAppVaultRef')
  [ -n "$NSMAP" ] || NSMAP=$(printf '%s' "$old" | jq -r '[.spec.namespaceMapping[] | "\(.destination):\(.source)"] | join(",")')
  RULE=$(printf '%s' "$old" | jq -r '.spec.recurrenceRule')
  if [ -z "$SC" ] && [ -z "$SCMAP" ]; then
    SCMAP=$(printf '%s' "$old" | jq -r '[(.spec.storageClassMapping // [])[] | "\(.destination):\(.source)"] | join(",")')
    if [ -z "$SCMAP" ]; then
      die "the existing AMR has no storageClassMapping, so the storage class on this cluster cannot be derived: give --storage-class or --storageclass-mapping"
    fi
  fi
  SRC_CTX=$REV_CTX
  SRC_NS=${NSMAP%%:*}      # source namespace of the new AMR = first destination namespace of the old one
  [ -n "$NS" ] || NS=$(printf '%s' "$old" | jq -r '.spec.namespaceMapping[0].source')
fi

# ---- inputs
[ -n "$NS" ] || die "-n DEST_NS is required (namespace of the relationship on this cluster)"
check_name "-n" "$NS"
[ -n "$SRC_VAULT" ] && [ -n "$DST_VAULT" ] || die "--source-appvault and --dest-appvault are required"
[ -n "$NSMAP" ] || NSMAP="$NS:$NS"
[ -n "$SRC_NS" ] || SRC_NS=${NSMAP%%:*}
if [ -n "$EVERY" ]; then
  [ -z "$RULE" ] || die "use --every-minutes or --recurrence-rule, not both"
  check_uint "--every-minutes" "$EVERY"; [ "$EVERY" -ge 1 ] || die "--every-minutes must be at least 1"
  RULE=$(printf 'DTSTART:20220101T000200Z\nRRULE:FREQ=MINUTELY;INTERVAL=%s' "$EVERY")
fi
[ -n "$RULE" ] || die "--every-minutes or --recurrence-rule is required (the replication interval)"
case "$RULE" in *RRULE:*) ;; *) die "--recurrence-rule must contain an RRULE: line (RFC 5545)" ;; esac

# ---- find the source application (name and UID) when not given
if [ -n "$REV" ] && [ -z "$SRC_APP" ]; then
  apps=$(kc_ctx "$SRC_CTX" -n "$SRC_NS" get "$(qual application)" -o json | jq -r '.items[].metadata.name')
  [ -n "$apps" ] || die "no Application in namespace $SRC_NS on context $SRC_CTX: give --source-app"
  [ "$(printf '%s\n' "$apps" | wc -l | tr -d ' ')" = 1 ] || die "several Applications in $SRC_NS on $SRC_CTX ($(printf '%s' "$apps" | tr '\n' ' ')): give --source-app"
  SRC_APP=$apps
fi
[ -n "$SRC_APP" ] || die "--source-app is required"
if [ -z "$SRC_UID" ]; then
  if [ "$DRY_RUN" = 1 ]; then
    SRC_UID="<uid-of-the-source-application>"; warn "dry run: the source Application UID is a placeholder"
  else
    [ -n "$SRC_CTX" ] || die "give --source-app-uid, or --source-context to read it from the source cluster"
    SRC_UID=$(kc_ctx "$SRC_CTX" -n "$SRC_NS" get "$(qual application)" "$SRC_APP" -o jsonpath='{.metadata.uid}') \
      || die "Application $SRC_APP not found in namespace $SRC_NS on context $SRC_CTX"
    [ -n "$SRC_UID" ] || die "could not read the UID of Application $SRC_APP"
  fi
fi

# ---- checks on the destination cluster (and a look at the source schedule)
if [ "$DRY_RUN" = 0 ]; then
  tp_preflight
  tp_require_exists appvault "$SRC_VAULT" "$TP_SYSTEM_NS"
  tp_require_exists appvault "$DST_VAULT" "$TP_SYSTEM_NS"
  dst_list=$(printf '%s' "$NSMAP" | tr ',' '\n' | sed 's/^[^:]*://')
  for d in $dst_list; do
    kc get namespace "$d" >/dev/null 2>&1 || die "destination namespace '$d' does not exist on this cluster: create it first (kubectl create namespace $d)"
  done
  if [ -n "$SRC_CTX" ]; then
    n=$(kc_ctx "$SRC_CTX" -n "$SRC_NS" get "$(qual schedule)" -o json 2>/dev/null \
      | jq --arg a "$SRC_APP" '[.items[] | select(.spec.applicationRef==$a and .spec.granularity=="Custom" and (.spec.enabled // true))] | length' 2>/dev/null || echo 0)
    [ "${n:-0}" -ge 1 ] || warn "no enabled Custom schedule for $SRC_APP in $SRC_NS on $SRC_CTX: without a replication schedule on the source nothing keeps being transferred (backupRetention 0, snapshotRetention 2; see the README). For a reverse resync one snapshot on the source is enough to start"
  fi
fi
[ -n "$SC$SCMAP" ] || warn "no storage class given: the destination's default storage class is used for all volumes"

# ---- build and run the CLI command
args=(create amr "$NAME" --source-app "$SRC_APP" --source-app-id "$SRC_UID"
      --source-app-vault "$SRC_VAULT" --destination-app-vault "$DST_VAULT"
      --namespace-mapping "$NSMAP" --recurrence-rule "$RULE" -n "$NS")
[ -z "$SC" ] || args+=(--storage-class "$SC")
[ -z "$SCMAP" ] || args+=(--storageclass-mapping "$SCMAP")
[ "$ANNOT_OLD" = 0 ] || args+=(--annotation "protect.trident.netapp.io/allow-promotion-with-older-snapshots=true")
[ -z "${TP_CONTEXT:-}" ] || args+=(--context "$TP_CONTEXT")
[ "${#EXTRA[@]}" -eq 0 ] || args+=("${EXTRA[@]}")

info "--- preview (nothing sent yet) ---"
tridentctl-protect "${args[@]}" --dry-run --output yaml
info "--- end of preview ---"
if [ "$ASSUME_YES" != 1 ] || [ "$DRY_RUN" = 1 ]; then
  info "Preview only. Check the output, ask the user, then re-run with --yes."
  exit 0
fi
tridentctl-protect "${args[@]}"
info "Created. Check progress with: ./amr-status.sh -n $NS --name $NAME${TP_CONTEXT:+ --context $TP_CONTEXT}"
