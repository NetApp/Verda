#!/usr/bin/env bash
# test-hook.sh - run a hook script by hand inside a pod before you trust it in a hook.
#
# Usage:
#   ./test-hook.sh --pod POD -n NAMESPACE --script FILE --yes [-c CONTAINER] [--shell sh|bash] [--keep] [--trace] -- ARG...
#
#   --pod POD         pod to test in (the one the hook will match)
#   -c CONTAINER      container in the pod (default: the pod's first container)
#   --script FILE     local script to copy to /tmp in the container and run
#   --shell S         interpreter, default sh (use bash for scripts that need it)
#   --trace           run with 'S -x'. OFF by default: the trace prints every command with its
#                     variables expanded, which includes passwords (PGPASSWORD=...) that scripts
#                     take from the container environment or arguments
#   --keep            leave the copy in /tmp (default: remove it afterwards)
#   --dry-run         show the commands, run nothing
#   ARG...            arguments after '--', passed to the script exactly as the ExecHook would
#                     (for example: pre)
#
# THIS RUNS THE SCRIPT ON A LIVE POD. A 'pre' hook typically quiesces the application (flush
# and lock, freeze, read-only) and only the matching 'post' run undoes it. Run both, in order,
# and tell the user before you start. Needs tar in the container (kubectl cp).
# Passwords in ARG... end up in this command line and in the shell history: pass test
# credentials only.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

POD="" NS="" CONT="" SCRIPT="" SHELLBIN=sh KEEP=0 ASSUME_YES=0 DRY_RUN=0 TRACE=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --pod) need_value "$1" "${2-}"; POD=$2; shift 2 ;;
    -n|--namespace) need_value "$1" "${2-}"; NS=$2; shift 2 ;;
    -c|--container) need_value "$1" "${2-}"; CONT=$2; shift 2 ;;
    --script) need_value "$1" "${2-}"; SCRIPT=$2; shift 2 ;;
    --shell) need_value "$1" "${2-}"; SHELLBIN=$2; shift 2 ;;
    --keep) KEEP=1; shift ;;
    --trace) TRACE=1; shift ;;
    --context) need_value "$1" "${2-}"; TP_CONTEXT=$2; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --) shift; break ;;
    *) die "unknown option $1 (see --help; script arguments go after --)" ;;
  esac
done
require_cmd kubectl
[ -n "$POD" ] && [ -n "$NS" ] && [ -n "$SCRIPT" ] || die "--pod, -n and --script are required"
[ -r "$SCRIPT" ] || die "cannot read $SCRIPT"
case "$SHELLBIN" in sh|bash) ;; *) die "--shell must be sh or bash" ;; esac

remote="/tmp/tp-hook-test-$$.sh"
copt=(); [ -z "$CONT" ] || copt=(-c "$CONT")
xopt=(); [ "$TRACE" = 1 ] && xopt=(-x)
echo "Will copy $SCRIPT to $NS/$POD:$remote and run:  $SHELLBIN ${xopt[*]-} $remote $*"
require_yes "This executes the script on a live pod."
if [ "$DRY_RUN" = 1 ]; then info "Dry run: nothing executed."; exit 0; fi

kc cp ${copt[@]+"${copt[@]}"} "$SCRIPT" "$NS/$POD:$remote"
rc=0
kc exec -n "$NS" ${copt[@]+"${copt[@]}"} "$POD" -- "$SHELLBIN" ${xopt[@]+"${xopt[@]}"} "$remote" "$@" || rc=$?
echo "exit code: $rc" >&2
if [ "$KEEP" = 0 ]; then kc exec -n "$NS" ${copt[@]+"${copt[@]}"} "$POD" -- rm -f "$remote" >/dev/null 2>&1 || warn "could not remove $remote in the pod"; fi
exit "$rc"
