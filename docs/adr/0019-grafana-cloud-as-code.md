# 0019. Grafana Cloud configuration managed from git

- Status: Accepted
- Date: 2026-12-30

## Context

Alerts are evaluated and sent from the Pi, so when the Pi or its alerting stops, nothing on the Pi can say so ([0013](0013-alerting.md)). Grafana Cloud IRM can notice the silence: a webhook integration has a heartbeat URL, and IRM pages when pings to it stop. That configuration lives outside the cluster, so Flux cannot apply it, and settings made by hand have no history or review. The repository and its Actions logs are public, while the heartbeat URL, the API token, the username and the stack address are private.

## Decision

- OpenTofu with the `grafana/grafana` provider manages IRM from `grafana-cloud/`: the heartbeat integration, its escalation chain and the operator's notification rules (Telegram, then email). OpenTofu, the provider and the lock file are pinned.
- The `Grafana Cloud` workflow plans on pull requests and applies on `main`. It skips pull requests from forks and bots, so an unreviewed provider update never runs with credentials.
- Credentials and private values are in `grafana-cloud/secrets.sops.env`, readable by the personal key and by an age key that only CI uses. The CI key can read no other file.
- State is in a private Cloudflare R2 bucket with a lock file, and OpenTofu encrypts state and plans before they leave the machine.
- `scripts/grafana-cloud/run.sh` runs OpenTofu for both CI and workstations. It prints only resource addresses, actions, the change summary and errors, because the provider does not mark the integration's link as sensitive. In CI it also masks every private value.

## Alternatives considered

- **Configuring IRM by hand**: less machinery, but no review, no history and no way to rebuild it.
- **healthchecks.io**: a simpler heartbeat, but one more vendor beside the Grafana Cloud stack that ADR 0013 already relies on.
- **Values in GitHub Actions secrets**: they would live outside the repository, with no history, and local runs would need a second copy.
- **Encrypted state committed to git**: needs no bucket, but has no locking and needs a commit after every apply.
- **A Grafana service account**: the provider accepts only an OnCall API token for notification rules, and that token covers every other resource too.

## Consequences

- IRM changes are reviewed as pull requests, and the plan shows what they do.
- A leaked CI key means rotating the file's data key, every value in it and the heartbeat URL, because old versions stay in the public history.
- The R2 token can write to the whole state bucket, so backups ([0014](0014-backups.md)) need a bucket and token of their own.
- The Telegram account link and the heartbeat interval have no provider setting and stay in the IRM console. The [runbook](../runbooks/grafana-cloud.md) covers both.
- The provider ignores notification rules it did not create, so rules added in the console go unnoticed.
