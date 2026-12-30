# AGENTS.md
Single source of truth for a homeserver k3s cluster (a Raspberry Pi 5 server plus a worker VM on a mini PC), delivered by Flux GitOps. Every change goes through git. Canonical; CLAUDE.md only imports it.
## Invariants
- No plaintext secrets, real domain, LAN IPs/subnets or host inventory in git: secrets are `*.sops.yaml` (SOPS + age), and only `provision/inventory.example.yml` is committed (`inventory.yml` is gitignored).
- Never `sops -d` to stdout or read the age key (`~/.config/sops/age/keys.txt`); edit with `sops <file>`.
- Agents are read-only against the node and cluster: changes arrive only via a merged PR (Flux applies it within minutes) or provisioning the human runs.
- Allowed: `kubectl get/describe/logs/wait`, `flux get`, `just provision-check`, requests to served endpoints. Never: other `kubectl` writes (incl. `rollout restart`), `flux reconcile/suspend/resume`, `just provision`, `just grafana-cloud`, changes over SSH.
- Never read Secret values from the cluster; `kubectl describe secret` shows key names.
- Work on a branch; never `git push` unless the human says so; the human merges PRs.
- Images pinned by digest and runnable on their node (arm64 Pi, amd64 worker, multi-arch for DaemonSets); the Pi has 8GB and the worker 24GB, so every workload sets requests and limits.
- Verify end to end after Flux applies a change before calling it done.
- Conventional Commits with the app as scope (`feat(grafana): ...`).
## Repo map
- `provision/`: Ansible for the nodes (OS, k3s, Flux install).
- `kubernetes/cluster/`: Flux entry point; `flux-system/flux-instance.yaml` defines Flux, `infrastructure.yaml` orders the platform layers.
- `kubernetes/infrastructure/`: `controllers/` (Traefik, cert-manager, external-dns, observability), then `configs/` (Gateway, issuers, wildcard cert, cloudflared).
- `kubernetes/apps/`: one directory per app (`pihole/`), applied by the `apps` Flux Kustomization after the platform layers.
- `tailscale/`: tailnet policy, applied by `.github/workflows/`.
- `grafana-cloud/`: OpenTofu for Grafana Cloud IRM, applied by `.github/workflows/`.
- `templates/app/`: skeleton for `kubernetes/apps/<app>/`.
- `docs/adr/`: decision records; add one for any architectural choice.
- `docs/runbooks/`: operational procedures.
- `.claude/`: agent permissions and hooks.
## App contract
- Each `kubernetes/apps/<app>/` has `kustomization.yaml`, a `helmrelease.yaml` or plain manifests, `secret.sops.yaml` if needed, and `README.md`; start from `templates/app/`.
- It owns its namespace, sets requests and limits, defines probes, and is exposed only by an HTTPRoute on the shared Gateway ([Traefik](kubernetes/infrastructure/controllers/traefik/README.md)); non-HTTP ports need an ADR (see [0016](docs/adr/0016-pihole-tailnet-dns.md)).
- Heavier apps run on the apps worker by tolerating and selecting `homeserver/pool`, as the template does; platform services stay on the Pi ([0017](docs/adr/0017-worker-vm.md)).
## Commands
- `just lint`: all pre-commit checks. `just validate`: render and schema-check the Flux manifests ([0018](docs/adr/0018-manifest-validation.md)). `just scan-history`: gitleaks over full history.
- `just provision-deps` / `provision-check` / `provision` / `kubeconfig`: node provisioning ([runbook](docs/runbooks/provision-node.md)).
- `just grafana-cloud plan|apply`: Grafana Cloud IRM ([runbook](docs/runbooks/grafana-cloud.md)). `just test-grafana-cloud`: its wrapper prints no private values.
## Docs
- Runbooks: [alerts](docs/runbooks/alerts.md), [secrets](docs/runbooks/secrets.md), [Flux](docs/runbooks/maintain-flux.md), [kernel updates](docs/runbooks/kernel-updates.md), [tailnet policy](docs/runbooks/tailscale-policy.md), [Grafana Cloud](docs/runbooks/grafana-cloud.md), [secret leak](docs/runbooks/secret-leak.md), [tailnet DNS](docs/runbooks/tailnet-dns.md), [worker VM](docs/runbooks/worker-vm.md). Decisions: [ADRs](docs/adr/README.md).
