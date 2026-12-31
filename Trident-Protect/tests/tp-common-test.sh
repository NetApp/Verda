#!/usr/bin/env bash
# Regression checks for lib/tp-common.sh helpers that build YAML or names. No cluster needed.
# Run: tests/tp-common-test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
lib="$here/../lib/tp-common.sh"
fail=0

check() { # check <description> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1"; echo "  expected: $2"; echo "  actual:   $3"; fail=1; fi
}
# run <function and args>: output of the function in a subshell with the library loaded, in a
# directory that holds files which would match a glob.
work=$(mktemp -d); touch "$work/x:gp3" "$work/app=shop" "$work/a=b"
# shellcheck disable=SC1090  # the path is built from this script's location
run() { ( cd "$work" && source "$lib" && "$@" 2>&1 ); }
rejects() { # rejects <description> <function and args>: must exit non-zero with ERROR
  local d=$1 out rc; shift
  out=$(run "$@"); rc=$?
  if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q '^ERROR:'; then echo "PASS  $d"; else echo "FAIL  $d (rc=$rc: $out)"; fail=1; fi
}

check "pairs_yaml keeps a '*' source" \
'  storageClassMapping:
    - source: "*"
      destination: "gp3"' "$(run pairs_yaml "  " storageClassMapping '*:gp3')"
check "pairs_yaml two pairs" \
'  namespaceMapping:
    - source: "a"
      destination: "b"
    - source: "c"
      destination: "d"' "$(run pairs_yaml "  " namespaceMapping 'a:b,c:d')"
rejects "pairs_yaml rejects empty input" pairs_yaml "  " storageClassMapping ''
rejects "pairs_yaml rejects a pair without destination" pairs_yaml "  " storageClassMapping 'a:'

check "matchlabels_yaml keeps '*' in a value" \
'  matchLabels:
    "app": "*"' "$(run matchlabels_yaml "  " 'app=*')"
rejects "matchlabels_yaml rejects empty input" matchlabels_yaml "  " ''
rejects "matchlabels_yaml rejects a label without '='" matchlabels_yaml "  " 'app'

rejects "resource_filter_yaml rejects empty names" resource_filter_yaml "  " include 'kind=Deployment;names='
rejects "resource_filter_yaml rejects empty labels" resource_filter_yaml "  " include 'kind=Deployment;labels='
rejects "resource_filter_yaml rejects an empty list item" resource_filter_yaml "  " include 'kind=Deployment;names=a|'
check "resource_filter_yaml accepts a list" '        names: ["db","web"]' \
  "$(run resource_filter_yaml "  " include 'kind=Deployment;names=db|web' | grep names)"

n=$(run default_name in-place-restore a23456789012345678901234567890123456)
check "default_name stays within 63 characters" "ok" "$([ "${#n}" -le 63 ] && echo ok || echo "len=${#n}")"
n=$(run default_name p 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')
check "default_name uses the room that is left" "ok" "$([ "${#n}" -eq 63 ] && echo ok || echo "len=${#n}")"
n=$(run default_name p 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa--b')
case "$n" in *--*) check "default_name leaves no double hyphen" "no" "yes: $n" ;; *) check "default_name leaves no double hyphen" "no" "no" ;; esac
rejects "default_name rejects a prefix that is too long" default_name "$(printf 'p%.0s' $(seq 1 50))" app

rm -rf "$work"
if [ "$fail" = 0 ]; then echo "all passed"; else echo "FAILED"; exit 1; fi
