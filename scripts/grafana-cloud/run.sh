#!/usr/bin/env bash
set -euo pipefail

action="${1:-}"
[[ "$action" == plan || "$action" == apply ]] || { echo "usage: ${0##*/} plan|apply" >&2; exit 2; }

vars=(AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_ENDPOINT_URL_S3 GRAFANA_ONCALL_ACCESS_TOKEN
  GRAFANA_ONCALL_URL TF_VAR_irm_username TF_VAR_state_passphrase)
for name in "${vars[@]}"; do
  [[ -n "${!name:-}" ]] || { echo "$name is missing or empty" >&2; exit 1; }
done
unset SOPS_AGE_KEY
cd "$(dirname "${BASH_SOURCE[0]}")/../../grafana-cloud"

mask() {
  [[ "${GITHUB_ACTIONS:-}" == true ]] || return 0
  printf '::add-mask::%s\n' "$@"
}

# Errors can show a value raw, URL-encoded or, for a URL, as a bare host.
for name in "${vars[@]}"; do
  value="${!name}"
  mask "$value" "$(jq -rn --arg v "$value" '$v | @uri')"
  if [[ "$value" == *://* ]]; then
    host="${value#*://}"
    mask "${host%%/*}"
  fi
done

run() {
  tofu "$@" 2>&1 | jq -rR 'fromjson? | objects |
    if .type == "planned_change" then "\(.change.action) \(.change.resource.addr)"
    elif .type == "change_summary" then ."@message"
    elif ."@level" == "error" then "error: \(.diagnostic.summary // ."@message")\n\(.diagnostic.detail // "" | gsub("Who:[^\n]*"; "Who: hidden"))"
    else empty end' || { echo "tofu $1 failed" >&2; return 1; }
}

run init -json
links="$(tofu state pull -no-color | jq -r '.. | .link? // empty')" || { echo "tofu state pull failed" >&2; exit 1; }
[[ -z "$links" ]] || while IFS= read -r link; do mask "$link"; done <<<"$links"

if [[ "$action" == plan ]]; then run plan -json -lock=false; else run apply -json -auto-approve; fi
