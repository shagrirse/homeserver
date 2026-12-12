# APP_NAME

What this app is and why it runs here.

- Namespace: `APP_NAME`
- Exposure: private (Tailscale) or public (Cloudflare Tunnel), via a shared Traefik route
- Probe: the route's blackbox target in `observability/helmrelease-alloy.yaml`, which P2 and SLO 3 read
- Secrets: list the keys in `secret.sops.yaml`, never the values
- Node: the apps worker (the template's `nodeSelector` and toleration) or the Pi, and why
- Data: PVC path under `/srv/k8s`, and how it is backed up. A PVC on the worker is backed up only by a backup job that tolerates `homeserver/pool`
- Upgrade notes: anything non-obvious when bumping the chart or image
