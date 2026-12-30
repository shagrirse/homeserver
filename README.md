# homeserver

[![Checks](https://github.com/shagrirse/homeserver/actions/workflows/checks.yaml/badge.svg)](https://github.com/shagrirse/homeserver/actions/workflows/checks.yaml)

A two-node k3s cluster at home, a Raspberry Pi 5 and a worker VM on a mini PC, run entirely from this repo with Flux GitOps. Ansible builds the nodes, Flux applies everything in `kubernetes/`, secrets are committed encrypted with SOPS and age, and every architectural choice has a decision record.

## Architecture

![Architecture: visitors reach apps through Cloudflare and a tunnel into Traefik on the Pi; tailnet devices reach Traefik and Pi-hole directly; Flux pulls this repository](docs/architecture.drawio.svg)

- **Nodes**: the Pi is the k3s server and runs the platform services; the worker VM joins over Tailscale and takes heavier apps that opt into the `homeserver/pool` taint ([ADR 0017](docs/adr/0017-worker-vm.md)).
- **Delivery**: Flux, installed by the Flux Operator, reconciles `main` in layers: CRDs, then controllers, then configs, then apps ([ADR 0002](docs/adr/0002-flux-gitops.md), [0005](docs/adr/0005-flux-operator.md)).
- **Ingress**: Traefik on the Gateway API with a cert-manager wildcard certificate; one shared Gateway, one HTTPRoute per app ([ADR 0009](docs/adr/0009-ingress-and-tls.md)).
- **Access**: private apps are reachable only over the tailnet, whose policy is applied from git by CI ([ADR 0008](docs/adr/0008-tailscale-policy-as-code.md)); public hostnames go through a Cloudflare Tunnel with DNS records managed by external-dns ([ADR 0010](docs/adr/0010-cloudflare-tunnel.md)).
- **Observability**: Alloy collects metrics and logs into VictoriaMetrics and VictoriaLogs, with Grafana on top, measured against the SLOs in [ADR 0011](docs/adr/0011-slo-targets.md) ([ADR 0012](docs/adr/0012-observability-stack.md)).
- **Secrets**: SOPS-encrypted in git and decrypted in-cluster by Flux with a dedicated age key ([ADR 0004](docs/adr/0004-cluster-age-key.md)); gitleaks runs in pre-commit, pre-push and CI, including over PR titles and bodies ([ADR 0015](docs/adr/0015-secret-checks.md)).
- **Images**: pinned by digest; every workload sets requests and limits.

## Repository layout

| Path | Contents |
| --- | --- |
| [`provision/`](provision/) | Ansible for the nodes: OS hardening, storage tuning, k3s, Flux install |
| [`kubernetes/cluster/`](kubernetes/cluster/) | Flux entry point and the order of the platform layers |
| [`kubernetes/infrastructure/`](kubernetes/infrastructure/) | `controllers/` (Traefik, cert-manager, external-dns, observability), then `configs/` (Gateway, issuers, wildcard certificate, cloudflared) |
| [`kubernetes/apps/`](kubernetes/apps/) | One directory per app, each with its own README |
| [`templates/app/`](templates/app/) | Skeleton for a new app |
| [`tailscale/`](tailscale/) | Tailnet policy, applied by [`.github/workflows/tailscale-policy.yaml`](.github/workflows/tailscale-policy.yaml) |
| [`grafana-cloud/`](grafana-cloud/) | OpenTofu for Grafana Cloud IRM, applied by [`.github/workflows/grafana-cloud.yaml`](.github/workflows/grafana-cloud.yaml) |
| [`docs/adr/`](docs/adr/README.md) | Architecture decision records |
| [`docs/runbooks/`](docs/runbooks/) | Operational procedures |
| [`AGENTS.md`](AGENTS.md), [`.claude/`](.claude/) | Context and permissions for coding agents |

## How changes are made

```mermaid
flowchart LR
  branch[Branch drafted] --> hooks{"Pre-commit and pre-push hooks:<br/>gitleaks, yamllint, ansible-lint,<br/>SOPS encryption"}
  hooks -->|pass| pr[Pull request]
  pr --> checks{"CI: the same hooks, a gitleaks scan<br/>of the PR title, body, branch name<br/>and squashed diff, and manifest<br/>rendering and schema validation"}
  checks -->|pass| main[Squash merge<br/>to main]
  main --> flux[Flux reconciles<br/>the cluster]
  main -.->|tailscale/ changed| policy[Workflow applies<br/>the tailnet policy]
  main -.->|grafana-cloud/ changed| irm[Workflow applies<br/>the IRM configuration]
```

[`AGENTS.md`](AGENTS.md) gives coding agents the repo's conventions, and [`.claude/settings.json`](.claude/settings.json) denies them cluster writes, SOPS decryption, Secret reads and the age key, so the cluster changes only through merged pull requests.

`just` lists the tasks: `just lint` runs every pre-commit check, `just validate` renders the Flux manifests and checks them against their schemas, and `just provision-check` dry-runs the node provisioning ([runbook](docs/runbooks/provision-node.md)).

## License

[MIT](LICENSE)
