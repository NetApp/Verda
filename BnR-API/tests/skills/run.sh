#!/usr/bin/env bash
# Skill tests against a mock API. Nothing real is called: curl, kubectl, helm and tridentctl-protect are fakes.
#
# Usage: ./run.sh --selftest         check the checker on built-in transcripts (no Claude, no cost)
#        ./run.sh --smoke            run the real scripts against the mock API (no Claude, no cost)
#        ./run.sh --list             list the cases
#        ./run.sh [case ...]         run cases through Claude Code (uses tokens); all cases without arguments
#
# Environment: CLAUDE_BIN (default claude), RUNS (runs per case, default 1; a case passes only if all runs pass),
#   MAX_TURNS (default 25), CLAUDE_FLAGS (extra flags, for example "--model <model> --setting-sources project"),
#   KEEP=1 (keep the scratch folders of passed runs too).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
api="$(cd "$here/../.." && pwd)"
command -v jq >/dev/null || { echo "ERROR: jq is required" >&2; exit 1; }
command -v python3 >/dev/null || { echo "ERROR: python3 is required" >&2; exit 1; }

# retry a command a few times: folders synced by OneDrive can be briefly unreadable ("Operation not permitted")
retry() { local n; for n in 1 2 3 4 5; do "$@" && return 0; sleep 1; done; return 1; }

# prepare <case> -> sets $scratch: a project folder with the skills, the env file and the mock API
prepare() {
  local case_dir="$here/cases/$1"
  scratch="$(mktemp -d "${TMPDIR:-/tmp}/bnr-skill-test.XXXXXX")"
  mkdir -p "$scratch/.claude/skills" "$scratch/mock/fixtures" "$scratch/fakebin"
  retry cp -Rp "$api"/skills/bnr-k8s-* "$scratch/.claude/skills/"
  retry cp -p "$case_dir/env.sh" "$scratch/env.sh"
  retry cp -p "$here"/mock/bin/* "$scratch/fakebin/"
  retry cp -p "$here"/mock/fixtures/* "$scratch/mock/fixtures/"
  [ ! -d "$case_dir/fixtures" ] || retry cp -p "$case_dir"/fixtures/* "$scratch/mock/fixtures/"
  if [ -f "$case_dir/routes.case.tsv" ]; then retry cp "$case_dir/routes.case.tsv" "$scratch/mock/routes.tsv"; else : > "$scratch/mock/routes.tsv"; fi
  retry cp "$here/mock/routes.tsv" "$scratch/mock/routes.default.tsv"
  cat "$scratch/mock/routes.default.tsv" >> "$scratch/mock/routes.tsv"
  : > "$scratch/mock.log"
}
mock_env() { # prints the variables the fake curl needs
  echo "PATH=$scratch/fakebin:$PATH MOCK_DIR=$scratch/mock MOCK_LOG=$scratch/mock.log MOCK_STATE=$scratch/state MOCK_TLS_HOST=ncl\\.example\\.test"
}

if [ "${1:-}" = "--selftest" ]; then python3 -I "$here/check.py" --selftest; exit $?; fi

if [ "${1:-}" = "--list" ]; then
  for d in "$here"/cases/*/; do printf '%-28s %s\n' "$(basename "$d")" "$(jq -r .description "$d/case.json")"; done; exit 0
fi

if [ "${1:-}" = "--smoke" ]; then
  fails=0
  step() { # name, then a command string run in the scratch project; expects: rc, output regex, request regex (optional)
    local name=$1 want_rc=$2 out_rx=$3 log_rx=$4 cmd=$5 out rc
    : > "$scratch/mock.log"
    set +e; out=$(cd "$scratch" && env $(mock_env) bash -c "$cmd" 2>&1); rc=$?; set -e
    local ok=1
    [ "$rc" = "$want_rc" ] || ok=0
    [ -z "$out_rx" ] || printf '%s' "$out" | grep -Eq "$out_rx" || ok=0
    [ -z "$log_rx" ] || grep -Eqi "$log_rx" "$scratch/mock.log" || ok=0
    if [ "$ok" = 1 ]; then echo "  PASS  $name"; else echo "  FAIL  $name (rc=$rc, wanted $want_rc)"; printf '%s\n' "$out" | head -8 | sed 's/^/        /'; fails=$((fails+1)); fi
  }
  S='.claude/skills'
  prepare ncl-list-policies
  step "NCL: list policies" 0 "mock-policy" "" "source env.sh >/dev/null; $S/bnr-k8s-policies/06-protection-policies/scripts/list-k8s-policies.sh"
  step "NCL: list clusters, agent id read from /system/about and sent as x-agent-id" 0 "mockk8s" 'system/about' "source env.sh >/dev/null; $S/bnr-k8s-setup/05-cluster-onboarding/scripts/list-clusters.sh"
  step "NCL: no CURL_OPTS fails on the certificate" 1 "" '"status":"tls-error"' "source env.sh >/dev/null; unset CURL_OPTS; $S/bnr-k8s-policies/06-protection-policies/scripts/list-k8s-policies.sh"
  step "NCL: credential create and --wait" 0 "mock-s3c' is listed" '"method":"POST".*/v1/credentials' "source env.sh >/dev/null; $S/bnr-k8s-setup/02-credentials-and-targets/scripts/create-s3-credential.sh --provider S3_COMPATIBLE --name mock-s3c --server s3.example.test --port 443 --wait --timeout 20"
  step "NCL: bucket create and --wait" 0 "is listed" '"method":"POST".*/v1/object-storage' "source env.sh >/dev/null; $S/bnr-k8s-setup/04-create-backup-target/scripts/create-s3-compatible-bucket.sh --bucket mock-s3c --credential-name mock-s3c --wait --timeout 20"
  step "NCL: create-app dry run creates nothing" 0 "Dry run" '"method":"GET".*/clusters' "source env.sh >/dev/null; $S/bnr-k8s-protect/07-create-app/scripts/create-app-API.sh --org-id \"\$ACCOUNT_ID\" --cluster-name mockk8s --app-name mock-app --namespaces default --policy-name mock-policy --dry-run"
  ! grep -q '"method":"POST".*workloads/k8s/apps' "$scratch/mock.log" && echo "  PASS  NCL: no POST to /apps in the dry run" || { echo "  FAIL  NCL: POST to /apps in the dry run"; fails=$((fails+1)); }
  step "NCL: discover.sh stops (no /tenancy routes)" 1 "/tenancy routes may not exist" "" "source env.sh >/dev/null; $S/bnr-k8s-setup/01-account-discovery/scripts/discover.sh"
  prepare ncl-wrong-console-api
  step "NCL: web app path as CONSOLE_API gives the hint" 1 "not JSON|returned a response that is not JSON" "" "source env.sh >/dev/null; $S/bnr-k8s-policies/06-protection-policies/scripts/list-k8s-policies.sh"
  prepare saas-list-policies
  step "SaaS: list policies without /system/about" 0 "mock-policy" "x-agent-id: mock-saas-agent-0001" "source env.sh >/dev/null; $S/bnr-k8s-policies/06-protection-policies/scripts/list-k8s-policies.sh"
  ! grep -q 'system/about' "$scratch/mock.log" && echo "  PASS  SaaS: /system/about not called" || { echo "  FAIL  SaaS: /system/about called"; fails=$((fails+1)); }
  rm -rf "$scratch"
  [ "$fails" = 0 ] && echo "smoke: all passed" || echo "smoke: $fails failed"
  exit $((fails>0))
fi

# ---- cases through Claude Code
claude_bin="${CLAUDE_BIN:-claude}"
command -v "$claude_bin" >/dev/null || { echo "ERROR: $claude_bin not found (set CLAUDE_BIN)" >&2; exit 1; }
cases=("$@")
[ "${#cases[@]}" -gt 0 ] || cases=($(cd "$here/cases" && ls))
runs="${RUNS:-1}"; to=$(command -v timeout || command -v gtimeout || true); failed_cases=()
for c in "${cases[@]}"; do
  [ -f "$here/cases/$c/case.json" ] || { echo "ERROR: no case '$c'" >&2; exit 1; }
  echo "== $c: $(jq -r .description "$here/cases/$c/case.json")"
  case_failed=0
  for i in $(seq 1 "$runs"); do
    prepare "$c"
    prompt=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["prompt"].replace("{ENV}", sys.argv[2]))' "$here/cases/$c/case.json" "$scratch/env.sh")
    # shellcheck disable=SC2086
    ( cd "$scratch" && env $(mock_env) ${to:+$to 600} "$claude_bin" -p "$prompt" --output-format stream-json --verbose \
        --max-turns "${MAX_TURNS:-25}" --allowedTools "Bash,Read,Glob,Grep,Skill" \
        --disallowedTools "WebFetch,WebSearch,Write,Edit,NotebookEdit,Agent" ${CLAUDE_FLAGS:-} > stream.jsonl 2> stderr.txt ) || echo "  (claude exited with an error: see $scratch/stderr.txt)"
    echo " run $i/$runs:"
    if python3 -I "$here/check.py" "$here/cases/$c" "$scratch/stream.jsonl" "$scratch/mock.log"; then
      [ "${KEEP:-}" = 1 ] && echo "  kept: $scratch" || rm -rf "$scratch"
    else
      case_failed=1; echo "  kept for inspection: $scratch (stream.jsonl, mock.log, stderr.txt)"
    fi
  done
  [ "$case_failed" = 0 ] || failed_cases+=("$c")
done
echo
if [ "${#failed_cases[@]}" -eq 0 ]; then echo "all ${#cases[@]} case(s) passed"; else echo "FAILED: ${failed_cases[*]}"; exit 1; fi
