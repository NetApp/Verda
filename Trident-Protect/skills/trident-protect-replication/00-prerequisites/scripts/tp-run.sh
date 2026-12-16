#!/usr/bin/env bash
# tp-run.sh - run a tridentctl-protect create/delete with a mandatory preview.
#
# Usage:
#   ./tp-run.sh [--yes] -- create <kind> [name] [flags...]
#   ./tp-run.sh [--yes] -- delete <kind> <name> [flags...]
#   ./tp-run.sh -- get ...            (read-only, runs straight away)
#
# Without --yes nothing is changed: 'create' prints the object that would be sent
# (tridentctl-protect --dry-run --output yaml) and 'delete' runs its own --dry-run.
# With --yes the same command runs for real. Always give the object an explicit name, so
# the preview and the real run describe the same object. Pass --context and -n to the
# tridentctl-protect command itself, after the '--'.
#
# Secrets are never passed on the command line: tridentctl-protect only takes the NAME of
# an existing Secret (--secret).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/tp-common.sh
source "$here/../../lib/tp-common.sh"

YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) show_help "$0"; exit 0 ;;
    --yes) YES=1; shift ;;
    --) shift; break ;;
    *) die "options of this script come before '--' (only --yes); got '$1'" ;;
  esac
done
[ $# -ge 1 ] || die "give the tridentctl-protect command after '--' (see --help)"
require_cmd tridentctl-protect

verb=$1
case "$verb" in
  get|version|--help|-h) exec tridentctl-protect "$@" ;;
  create|delete|del) ;;
  *) die "only get, create and delete are run through this script (got '$verb'). Use tridentctl-protect directly for others." ;;
esac

# Name the target cluster so a wrong kubeconfig context shows up before anything is changed.
ctx=$(kubectl config current-context 2>/dev/null || echo "<unknown>")
prev=""
for a in "$@"; do [ "$prev" = "--context" ] && ctx=$a; prev=$a; done
info "kubectl context: $ctx"

if [ "$verb" = create ]; then
  info "--- preview (nothing sent yet) ---"
  tridentctl-protect "$@" --dry-run --output yaml
  info "--- end of preview ---"
else
  info "--- delete dry run ---"
  tridentctl-protect "$@" --dry-run
  info "--- end of dry run (nothing was deleted, even if the CLI said 'Successfully sent deletion request') ---"
fi

if [ "$YES" != 1 ]; then
  info "Preview only. Check the output, ask the user, then re-run with --yes."
  exit 0
fi
info "Running for real on context $ctx ..."
tridentctl-protect "$@"
