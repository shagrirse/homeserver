# Grafana Cloud IRM

`grafana-cloud/` describes the IRM heartbeat integration, its escalation chain and the operator's notification rules. The `Grafana Cloud` workflow applies it. Why: [ADR 0019](../adr/0019-grafana-cloud-as-code.md).

The heartbeat pages when pings to its URL stop for 10 minutes: a Telegram message from Grafana's bot, then an email.

## Making a change

1. Edit `grafana-cloud/*.tf` on a branch and open a pull request.
2. Read the workflow's `plan` run. It lists each resource and action, without attribute values.
3. Merge. The `apply` run on `main` makes it live.

To plan from a workstation, which needs the personal age key:

```sh
just grafana-cloud plan
```

`just grafana-cloud apply` applies the working tree in the same way. The output leaves out attribute values, and anything OpenTofu prints that is not JSON.

## One-time setup

1. In the Grafana Cloud stack, under **Alerts & IRM > IRM > Settings > Admin & API**, create an API token and note the API URL.
2. In the IRM user profile, connect Telegram, check the email address, and delete every rule under **Default** notification rules. OpenTofu does not see rules made by hand, so an old one sends a second notification.
3. In Cloudflare R2, create a private bucket named `homeserver` and an API token with Object Read & Write on that bucket only.
4. Create the CI key. It goes to GitHub and, as a backup, into the provisioning secrets. Only its public key is printed:

   ```sh
   key=$(age-keygen 2>/dev/null)
   printf '%s\n' "$key" | age-keygen -y
   printf '%s\n' "$key" | gh secret set SOPS_AGE_KEY
   printf '%s\n' "$key" | jq -Rs . \
     | sops set --value-stdin provision/secrets.sops.yaml '["grafana_cloud_ci_age_key"]'
   unset key
   ```

5. Put the public key in the `grafana-cloud/` rule of `.sops.yaml`.
6. Run `sops grafana-cloud/secrets.sops.env` and fill in:

   | Name | Value |
   | --- | --- |
   | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | The R2 token's S3 credentials |
   | `AWS_ENDPOINT_URL_S3` | The R2 account's S3 endpoint, without the bucket name |
   | `GRAFANA_ONCALL_ACCESS_TOKEN` | The IRM API token |
   | `GRAFANA_ONCALL_URL` | The IRM API URL |
   | `TF_VAR_irm_username` | The operator's Grafana username |
   | `TF_VAR_state_passphrase` | Output of `openssl rand -hex 32`, with a copy in the password manager |

7. After the first apply, open the integration's **Heartbeat Settings** and check that the interval is 10 minutes. If it is not, set it there: the provider has no setting for it.

## Rotating values

Change a value with `sops grafana-cloud/secrets.sops.env`, check it with `just grafana-cloud plan`, and merge the file. Revoke the old credential after the `apply` run succeeds.

- **R2 token or IRM API token**: create the new one first, next to the old one.
- **CI key**: repeat steps 4 and 5 of the setup, run `sops updatekeys grafana-cloud/secrets.sops.env` and `sops rotate -i grafana-cloud/secrets.sops.env`, and merge. If the old key leaked, revoke the R2 token and the IRM API token at once. After the `sops rotate`, change every value in the file and replace the heartbeat URL, which those credentials could read. The old key still decrypts the versions in git history, and `updatekeys` alone keeps the data key it can read there, which would open the new values too.
- **State passphrase**: the new one cannot read the existing state. Delete `opentofu/grafana-cloud.tfstate` from the bucket, change the value, and [rebuild the state](#rebuilding-lost-state) before merging.
- **Heartbeat URL**: whoever has it can keep the heartbeat alive while the Pi is down. Replace the integration to get a new one, then set it as `IRM_HEARTBEAT_URL` in `kubernetes/infrastructure/controllers/observability/secret-alerting.sops.env`, and after the merge confirm that Heartbeat Settings shows a recent ping. Nothing else reports a wrong URL. The new heartbeat starts with its first ping, and its interval needs the check in step 7 of the setup. Run `just grafana-cloud plan` first to prepare the working directory:

  ```sh
  sops exec-env grafana-cloud/secrets.sops.env \
    'tofu -chdir=grafana-cloud apply -replace=grafana_oncall_integration.heartbeat'
  ```

## Reading the heartbeat URL

Copy it from the integration's **Heartbeat Settings** in IRM. It is also the `heartbeat_url` output. It ends in `/heartbeat/`: the integration's main URL, without that part, opens an alert on every request instead of recording a ping.

## Clearing a stale lock

A run that was killed during an apply leaves the state locked, and later applies fail with `Error acquiring the state lock`. Plans do not take the lock. Check that no apply is running, prepare the working directory with a plan, then use the `ID` from the error:

```sh
just grafana-cloud plan
sops exec-env grafana-cloud/secrets.sops.env 'tofu -chdir=grafana-cloud force-unlock <id>'
```

## Rebuilding lost state

Without its state, OpenTofu plans to create everything again. Import the existing resources instead, which also keeps the heartbeat URL.

1. Run `just grafana-cloud plan` to prepare the working directory.
2. List the IDs:

   ```sh
   sops exec-env grafana-cloud/secrets.sops.env '
     for kind in integrations escalation_chains escalation_policies personal_notification_rules; do
       echo "$kind"
       curl -fsS -H "Authorization: $GRAFANA_ONCALL_ACCESS_TOKEN" "${GRAFANA_ONCALL_URL%/}/api/v1/$kind/" \
         | jq -c ".results[] | {id, name, type, position, important, user_id}"
     done'
   ```

3. Import each one with its ID:

   | Listed under | Address |
   | --- | --- |
   | `integrations` | `grafana_oncall_integration.heartbeat` |
   | `escalation_chains` | `grafana_oncall_escalation_chain.operator` |
   | `escalation_policies` | `grafana_oncall_escalation.notify_operator` |
   | `personal_notification_rules`, the operator's with `important: false`, position 0 | `grafana_oncall_user_notification_rule.telegram` |
   | `personal_notification_rules`, the operator's with `important: false`, position 1 | `grafana_oncall_user_notification_rule.email` |

   ```sh
   sops exec-env grafana-cloud/secrets.sops.env 'tofu -chdir=grafana-cloud import <address> <id>'
   ```

4. Run `just grafana-cloud plan` again. It should print `Plan: 0 to add, 0 to change, 0 to destroy.`
