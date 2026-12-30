#!/usr/bin/env bash
# Regression test for run.sh. Runs a copy of it against a fake tofu that leaks canary
# values the way the real one can, and asserts that they never reach the output.
set -uo pipefail

# GitHub always sets the first; only the cases that need them set them again.
unset GITHUB_ACTIONS SOPS_AGE_KEY

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/scripts/grafana-cloud" "$tmp/grafana-cloud"
cp "$here/run.sh" "$tmp/scripts/grafana-cloud/" || exit 1

link='https://irm.example.invalid/integrations/v1/webhook/canary-link/'
token='canary-token/+='
values=(
  AWS_ACCESS_KEY_ID=canary-key-id
  AWS_SECRET_ACCESS_KEY=canary-secret/+=
  AWS_ENDPOINT_URL_S3=https://canary-account.r2.example.invalid
  "GRAFANA_ONCALL_ACCESS_TOKEN=$token"
  GRAFANA_ONCALL_URL=https://canary-oncall.example.invalid/oncall
  TF_VAR_irm_username=canary-user@example.invalid
  TF_VAR_state_passphrase=canary-passphrase
)

cat >"$tmp/bin/tofu" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_DIR/calls"
printenv >"$FAKE_DIR/env"
if [[ "$1" == state ]]; then
  [[ "${FAKE_FAIL:-}" != state ]] || { echo "state reason" >&2; exit 1; }
  [[ -n "${FAKE_NO_STATE:-}" ]] ||
    jq -n --arg link "$FAKE_LINK" '{resources: [{instances: [{attributes: {link: $link}}]}]}'
  exit 0
fi
echo "$FAKE_LINK $GRAFANA_ONCALL_ACCESS_TOKEN"
echo "$FAKE_LINK $GRAFANA_ONCALL_ACCESS_TOKEN" >&2
echo 42
jq -nc --arg v "$FAKE_LINK $GRAFANA_ONCALL_ACCESS_TOKEN" '{"@level": "info", "@message": $v, type: "outputs", outputs: {heartbeat_url: {value: $v}}}'
if [[ "${FAKE_FAIL:-}" == "$1" ]]; then
  echo '{"@level":"error","@message":"Error: summary text","type":"diagnostic","diagnostic":{"severity":"error","summary":"summary text","detail":"detail text\nID: lock-id\nWho: someone@workstation\nVersion: 1"}}'
  exit 1
fi
[[ "$1" != init ]] || exit 0
echo '{"@level":"info","@message":"planned","type":"planned_change","change":{"action":"create","resource":{"addr":"grafana_oncall_integration.heartbeat"}}}'
echo '{"@level":"info","@message":"Plan: 1 to add, 0 to change, 0 to destroy.","type":"change_summary"}'
FAKE
chmod +x "$tmp/bin/tofu"

failures=0
fail() {
  printf 'FAIL %s: %s\n' "$name" "$1"
  failures=$((failures + 1))
}

# start <name> <action> [VAR=value...]: runs run.sh with the seven values and any
# overrides, and leaves its output in $out, its exit code in $rc and tofu's calls in $calls.
start() {
  name=$1
  local action=$2
  shift 2
  rm -f "$tmp/calls" "$tmp/env"
  rc=0
  out="$(/usr/bin/env PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAKE_LINK="$link" "${values[@]}" "$@" \
    "$tmp/scripts/grafana-cloud/run.sh" "$action" 2>&1)" || rc=$?
  calls="$(cat "$tmp/calls" 2>/dev/null)"
  printf 'run  %s\n' "$name"
}
succeeds() { [[ $rc == 0 ]] || fail "exit $rc: $out"; }
stops() { [[ $rc != 0 ]] || fail "exit 0"; }
prints() { grep -qF -- "$1" <<<"$out" || fail "output lacks '$1': $out"; }
called() { grep -q -- "$1" <<<"$calls" || fail "tofu was not called with '$1'"; }
not_called() { ! grep -q -- "$1" <<<"$calls" || fail "tofu was called with '$1'"; }
no_canary() { ! grep -v '^::add-mask::' <<<"$out" | grep -q canary || fail "output contains a private value"; }

start plan_ok plan
succeeds
prints 'create grafana_oncall_integration.heartbeat'
prints 'Plan: 1 to add, 0 to change, 0 to destroy.'
called '^plan .*-lock=false'
no_canary

start apply_ok apply
succeeds
called '^apply '
not_called '-lock=false'
no_canary

for step in init plan apply; do
  action=$step
  [[ $step != init ]] || action=plan
  start "${step}_failure" "$action" FAKE_FAIL="$step" GITHUB_ACTIONS=true
  stops
  prints 'summary text'
  prints 'detail text'
  no_canary
done
start init_failure_stops_early plan FAKE_FAIL=init
not_called '^plan'

start state_pull_failure plan FAKE_FAIL=state
stops
prints 'state reason'
not_called '^plan'
no_canary

start lock_owner_hidden apply FAKE_FAIL=apply
stops
prints 'ID: lock-id'
! grep -q workstation <<<"$out" || fail "output names the machine that holds the lock"

start no_state plan FAKE_NO_STATE=1
succeeds
called '^plan'

start missing_value plan GRAFANA_ONCALL_URL=
stops
prints GRAFANA_ONCALL_URL
[[ -z "$calls" ]] || fail "tofu was called"

start masks plan GITHUB_ACTIONS=true
succeeds
for entry in "${values[@]}"; do
  value="${entry#*=}"
  prints "::add-mask::$value"
  prints "::add-mask::$(jq -rn --arg v "$value" '$v | @uri')"
done
for mask in canary-account.r2.example.invalid canary-oncall.example.invalid "$link"; do
  grep -qxF -- "::add-mask::$mask" <<<"$out" || fail "no mask for $mask"
done
no_canary

start no_masks_locally plan
! grep -qF '::add-mask::' <<<"$out" || fail "printed a mask line"

start key_hidden plan SOPS_AGE_KEY=canary-age-key
succeeds
! grep -q '^SOPS_AGE_KEY=' "$tmp/env" || fail "tofu can read SOPS_AGE_KEY"

if ((failures)); then
  printf '%d check(s) failed\n' "$failures"
  exit 1
fi
echo "all passed"
