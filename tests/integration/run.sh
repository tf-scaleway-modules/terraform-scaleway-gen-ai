#!/usr/bin/env bash
# Integration test of the module against a real Scaleway project (terraform-testing).
#
#   MODE=owner    tests/integration/run.sh   GPU-free fixture, owner key (creates IAM objects)
#   MODE=least    tests/integration/run.sh   same fixture without IAM, least-privilege key; prints
#                                            SKIPPED when SCW_ACCESS_KEY_LEAST / SCW_SECRET_KEY_LEAST are unset
#   MODE=complete tests/integration/run.sh   examples/complete: ONE GPU deployment (billed), smoke call
#
# Environment:
#   SCW_ACCESS_KEY, SCW_SECRET_KEY   key of the mode (never printed, never in an argument list)
#   SCW_DEFAULT_PROJECT_ID           sandbox project
#   SCW_DEFAULT_ORGANIZATION_ID      organization (IAM objects of owner and complete)
#   RUN_SUFFIX                       optional, default CI_PIPELINE_ID or the epoch
#   IT_CUSTOM_MODEL_URL              optional, MODE=complete registers this custom model too
#
# owner/least: plan (a random sentinel token must not appear in the plan of a custom
# model), apply, server-side assertions with the scw CLI, a plan-only catalog
# deployment against the live catalog, empty second plan, destroy, leftovers listing.
# complete: apply, deployment ready, authenticated smoke call, the same call without
# a key refused, empty second plan, a plan-only closing of the public endpoint that
# must REPLACE the deployment, destroy, leftovers listing. Everything is destroyed
# on exit, also on failure and on SIGINT/SIGTERM. Leftovers are only listed by
# prefix, never deleted by prefix. Secrets are searched for with
# `grep -qF -f <(printf ...)` and never printed.
set -euo pipefail
set +x

mode=${MODE:?set MODE to owner, least or complete}
if [ "$mode" = least ]; then
  if [ -z "${SCW_ACCESS_KEY_LEAST:-}" ] || [ -z "${SCW_SECRET_KEY_LEAST:-}" ]; then
    echo "integration[least]: SKIPPED, SCW_ACCESS_KEY_LEAST / SCW_SECRET_KEY_LEAST are not set (TESTING.md)"
    exit 0
  fi
  export SCW_ACCESS_KEY=$SCW_ACCESS_KEY_LEAST SCW_SECRET_KEY=$SCW_SECRET_KEY_LEAST
fi
: "${SCW_ACCESS_KEY:?set SCW_ACCESS_KEY (see TESTING.md)}"
: "${SCW_SECRET_KEY:?set SCW_SECRET_KEY}"
project_id=${SCW_DEFAULT_PROJECT_ID:?set SCW_DEFAULT_PROJECT_ID}
export SCW_DEFAULT_REGION=fr-par

prefix=tfmod-gen-ai-it
raw_suffix=$(printf '%s' "${RUN_SUFFIX:-${CI_PIPELINE_ID:-$(date +%s)}}" | tr -c 'a-z0-9-' '-')
name="$prefix-${raw_suffix%-}"
[ "$mode" = owner ] || name="$name-$mode"

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
case $mode in
  owner | least) dir=$root/tests/integration ;;
  complete) dir=$root/examples/complete ;;
  *)
    echo "integration: MODE must be owner, least or complete" >&2
    exit 1
    ;;
esac
work=$(mktemp -d)
state=$work/terraform.tfstate
printf '%s\n' "-no-secret-yet-" >"$work/redact"
: >"$work/stderr.txt"
export TF_IN_AUTOMATION=1 TF_INPUT=0 TF_DATA_DIR=$work/.terraform
expires_at=$(date -u -d '+2 days' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v+2d +%Y-%m-%dT%H:%M:%SZ)
export TF_VAR_project_id=$project_id TF_VAR_api_key_expires_at=$expires_at TF_VAR_expires_at=$expires_at
if [ "$mode" = complete ]; then
  export TF_VAR_name_prefix=$name
  [ -z "${IT_CUSTOM_MODEL_URL:-}" ] || export TF_VAR_custom_model_url=$IT_CUSTOM_MODEL_URL
else
  export TF_VAR_name=$name
  [ "$mode" = owner ] || export TF_VAR_iam=false
fi

log() { echo "integration[$mode]: $*"; }
fail() {
  echo "integration[$mode]: FAIL: $*" >&2
  exit 1
}

# tofu with stderr captured: on failure it is printed with every known secret removed,
# never raw to the job log. Secrets read later are added to $work/redact.
tf() {
  local rc=0
  tofu -chdir="$dir" "$@" 2>>"$work/stderr.txt" || rc=$?
  if [ "$rc" -ne 0 ] && [ -s "$work/stderr.txt" ]; then
    grep -avF -f "$work/redact" "$work/stderr.txt" | tail -40 >&2 || true
  fi
  : >"$work/stderr.txt"
  return "$rc"
}
tfs() { tf "$1" -no-color -state="$state" "${@:2}"; }

# Prints the resources whose name (or description) starts with the prefix. Only lists.
list_leftovers() {
  local c out found=0
  for c in "inference deployment list" "inference model list" "iam application list" "iam policy list" \
    "iam api-key list" "secret secret list" "vpc private-network list" "vpc vpc list"; do
    # shellcheck disable=SC2086 # $c is a fixed multi-word command
    out=$(scw $c -o json 2>/dev/null | PREFIX=$name python3 -I -c '
import json, os, sys
p = os.environ["PREFIX"]
try:
    items = json.load(sys.stdin) or []
except ValueError:
    items = []
for i in items:
    label = i.get("name") or i.get("description") or ""
    if label.startswith(p):
        print("  %s  %s" % (i.get("id") or i.get("access_key"), label))') || true
    if [ -n "$out" ]; then
      echo "leftover [$c]:"
      echo "$out"
      found=1
    fi
  done
  return $found
}

destroyed=false
cleanup() {
  local rc=$?
  trap - EXIT INT TERM
  set +x
  if ! $destroyed && [ -f "$state" ]; then
    log "destroying"
    if ! tfs destroy -auto-approve >/dev/null; then
      echo "integration[$mode]: destroy FAILED; state kept in $work (TF_DATA_DIR=$work/.terraform); listing what is left (nothing is deleted by prefix):" >&2
      list_leftovers >&2 || true
      exit 1
    fi
    destroyed=true
  fi
  if $destroyed || [ ! -f "$state" ]; then
    if ! list_leftovers >"$work/leftovers.txt"; then
      cat "$work/leftovers.txt" >&2
      echo "integration[$mode]: FAIL: resources named $name* are left" >&2
      rc=1
    else
      log "no leftover named $name*"
    fi
    rm -rf "$work"
  fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Fails when the secret held in the variable named $1 appears in the files $2...
# The secret goes to grep through a process substitution, never through argv.
assert_absent() {
  local var=$1 file rc
  shift
  for file in "$@"; do
    [ -s "$file" ] || fail "cannot check for $var: ${file##*/} is missing or empty"
    rc=0
    grep -aqF -f <(printf '%s' "${!var}") "$file" || rc=$?
    case $rc in
      0) fail "a secret ($var) appears in ${file##*/}" ;;
      1) ;;
      *) fail "grep failed on ${file##*/}" ;;
    esac
  done
}

init() { tf init -no-color -input=false >/dev/null; }

second_plan_empty() {
  local rc=0
  tfs plan -detailed-exitcode >"$work/plan2.txt" || rc=$?
  [ "$rc" -eq 0 ] || {
    sed -n '/will be\|must be\|forces replacement/,+10p' "$work/plan2.txt" | head -60 >&2 || true
    fail "second plan is not empty (exit $rc)"
  }
  log "second plan empty"
}

# Plans with extra TF_VAR_* set by the caller; prints the JSON plan to $work/plan.json.
plan_json() {
  tfs plan -out="$work/plan.bin" >"$work/plan.txt"
  tf show -no-color -json "$work/plan.bin" >"$work/plan.json"
}

json() { python3 -I -c "$1" "${@:2}"; }

run_fixture() {
  init

  # S1: a custom model token (random sentinel) must stay out of the plan. Plan only: no model is created.
  local token_sentinel
  token_sentinel=it-$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
  printf '%s\n' "$token_sentinel" >>"$work/redact"
  TF_VAR_custom_model_url=https://huggingface.co/tfmod/it-plan-only TF_VAR_custom_model_token=$token_sentinel plan_json
  assert_absent token_sentinel "$work/plan.txt" "$work/plan.json"
  log "custom model token absent from plan output and plan JSON"
  # A saved plan file is a zip: unpack it to search its members. The Scaleway provider (SDKv2
  # shim) keeps write-only values in its private planned data inside the plan file, so this is
  # reported, not asserted: plan files are secrets (SECURITY.md).
  mkdir "$work/planx"
  python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$work/plan.bin" "$work/planx"
  if grep -rqaF -f <(printf '%s' "$token_sentinel") "$work/planx"; then
    log "NOTE: the plan FILE contains the write-only token (provider private data): never persist or upload plan files"
  else
    log "the plan file does not contain the write-only token"
  fi
  rm -rf "$work/planx"

  plan_json
  tfs apply -auto-approve "$work/plan.bin" >/dev/null
  log "applied"

  if [ "$mode" = owner ]; then
    local secret_id
    secret_id=$(tf output -state="$state" -raw secret_id)
    secret_id=${secret_id#*/}
    scw secret secret get "$secret_id" -o json | json '
import json, sys
s = json.load(sys.stdin)
assert s["name"].startswith(sys.argv[1]) and s["project_id"] == sys.argv[2], "secret"' "$name" "$project_id" ||
      fail "secret not found in the project"
    check_iam "$secret_id"
  fi

  # Plan-only: a catalog deployment reads the live catalog and runs the node type / EULA preconditions.
  TF_VAR_deployment=true plan_json
  json '
import json, sys
p = json.load(open(sys.argv[1]))
creates = [c["address"] for c in p["resource_changes"] if c["change"]["actions"] == ["create"]]
assert any(a.startswith("module.gen_ai.scaleway_inference_deployment.this") for a in creates), creates
assert not any(c["change"]["actions"] in (["delete"], ["delete", "create"]) for c in p["resource_changes"]), "unexpected destroy"' "$work/plan.json" ||
    fail "the plan-only catalog deployment is not a plain addition"
  log "catalog model resolved from the live catalog; plan-only deployment passes its preconditions (nothing applied)"

  second_plan_empty
}

# Server-side IAM assertions and the S1 proof on the real secret key (owner mode).
check_iam() {
  local secret_id=$1 app_id policy_id access_key
  app_id=$(tf output -state="$state" -raw iam_application_id)
  policy_id=$(tf output -state="$state" -raw iam_policy_id)
  access_key=$(tf output -state="$state" -raw iam_api_key_access_key)

  scw iam rule list "policy-id=$policy_id" -o json | json '
import json, sys
rules = json.load(sys.stdin)
assert len(rules) == 1, rules
r = rules[0]
assert r["project_ids"] == [sys.argv[1]], "rule is not scoped to the project: %s" % r
assert r["permission_set_names"] == ["GenerativeApisModelAccess"], r["permission_set_names"]' "$project_id" ||
    fail "policy rule"
  scw iam policy get "$policy_id" -o json | json '
import json, sys
assert json.load(sys.stdin)["application_id"] == sys.argv[1]' "$app_id" || fail "policy is not attached to the application"
  scw iam api-key get "$access_key" -o json | json '
import json, sys
k = json.load(sys.stdin)["APIKey"]
assert k["application_id"] == sys.argv[1], "key not bound to the application"
assert k["expires_at"], "key has no expiry"' "$app_id" || fail "API key"
  log "application, project-scoped least-privilege policy and expiring API key exist"

  # The secret key lives in Secret Manager and nowhere else.
  local api_secret
  api_secret=$(scw secret version access "$secret_id" revision=latest_enabled raw=true)
  [ -n "$api_secret" ] || fail "no secret key in Secret Manager"
  printf '%s\n' "$api_secret" >>"$work/redact"
  tf show -no-color -json "$work/plan.bin" >"$work/plan-show.json"
  # Positive control: the same search finds the (non-secret) access key in the state file.
  grep -aqF -f <(printf '%s' "$access_key") "$state" || fail "search control: the access key is not in the state file"
  assert_absent api_secret "$state" "$work/plan-show.json" "$work/plan.txt"
  log "API key secret is in Secret Manager and absent from state, plan output and plan JSON"
}

run_complete() {
  init
  plan_json
  tfs apply -auto-approve "$work/plan.bin" >"$work/apply.txt"
  log "applied"
  local out=$work/outputs.json
  tf output -no-color -state="$state" -json >"$out"

  local dep_id url model secret_id access_key
  dep_id=$(json 'import json,sys; print(json.load(open(sys.argv[1]))["deployments"]["value"]["embeddings"]["id"].split("/")[-1])' "$out")
  url=$(json 'import json,sys; print(json.load(open(sys.argv[1]))["deployments"]["value"]["embeddings"]["public_endpoint"]["url"])' "$out")
  secret_id=$(json 'import json,sys; print(json.load(open(sys.argv[1]))["api_key_secret_id"]["value"].split("/")[-1])' "$out")
  access_key=$(json 'import json,sys; print(json.load(open(sys.argv[1]))["iam_api_key_access_key"]["value"])' "$out")

  scw inference deployment get "$dep_id" -o json | json '
import json, sys
d = json.load(sys.stdin)
assert d["status"] == "ready", d["status"]
assert d["node_type_name"] == "L4", d["node_type_name"]
eps = d["endpoints"]
assert len(eps) == 2, "expected a private and a public endpoint"
assert all(not e.get("disable_auth") for e in eps), "authentication is off on an endpoint"
assert sum(1 for e in eps if e.get("private_network")) == 1 and sum(1 for e in eps if e.get("public_network") is not None) == 1' ||
    fail "deployment state"
  log "deployment ready on L4 with a private and an authenticated public endpoint"

  # Smoke calls: the key is read into a variable and handed to curl through stdin only.
  local api_secret code
  api_secret=$(scw secret version access "$secret_id" revision=latest_enabled raw=true)
  [ -n "$api_secret" ] || fail "no secret key in Secret Manager"
  printf '%s\n' "$api_secret" >>"$work/redact"
  grep -aqF -f <(printf '%s' "$access_key") "$state" || fail "search control: the access key is not in the state file"
  assert_absent api_secret "$state" "$out" "$work/apply.txt" "$work/plan.txt" "$work/plan.json"
  log "API key secret is absent from state, outputs, apply and plan output"

  model=$(printf 'header = "Authorization: Bearer %s"\n' "$api_secret" | curl --config - -fsS --retry 6 --retry-all-errors --retry-delay 10 "$url/v1/models" |
    json 'import json,sys; print(json.load(sys.stdin)["data"][0]["id"])') || fail "GET /v1/models with the key"
  code=$(printf 'header = "Authorization: Bearer %s"\n' "$api_secret" |
    curl --config - -sS -o "$work/embed.json" -w '%{http_code}' -H 'Content-Type: application/json' \
      -d "{\"model\": \"$model\", \"input\": \"integration test\"}" "$url/v1/embeddings")
  [ "$code" = 200 ] || fail "embeddings with the key returned HTTP $code"
  json 'import json,sys; v=json.load(open(sys.argv[1]))["data"][0]["embedding"]; assert len(v) > 10, len(v)' "$work/embed.json" || fail "no embedding vector"
  log "authenticated call: HTTP 200 and an embedding vector"
  code=$(curl -sS -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' \
    -d "{\"model\": \"$model\", \"input\": \"integration test\"}" "$url/v1/embeddings")
  case $code in 401 | 403) log "unauthenticated call refused: HTTP $code" ;; *) fail "unauthenticated call returned HTTP $code" ;; esac
  scw iam api-key get "$access_key" -o json >/dev/null || fail "API key not found"

  second_plan_empty

  # Fail closed: closing the public endpoint must replace the deployment (plan only: no second GPU).
  TF_VAR_public_endpoint=false plan_json
  json '
import json, sys
p = json.load(open(sys.argv[1]))
acts = {c["address"]: c["change"]["actions"] for c in p["resource_changes"]}
dep = [a for a in acts if a.startswith("module.gen_ai.scaleway_inference_deployment.this")]
assert len(dep) == 1 and sorted(acts[dep[0]]) == ["create", "delete"], acts' "$work/plan.json" ||
    fail "closing the public endpoint does not replace the deployment"
  log "closing the public endpoint plans a replacement of the deployment (fail closed)"
}

case $mode in
  owner | least) run_fixture ;;
  complete) run_complete ;;
esac

tfs destroy -auto-approve >/dev/null
destroyed=true
log "destroyed"
log "PASS"
