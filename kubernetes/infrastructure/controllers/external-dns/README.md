# external-dns

Keeps the zone's DNS records in step with `DNSEndpoint` objects in git, so a record is a reviewed change like any route. Decision: [ADR 0010](../../../../docs/adr/0010-cloudflare-tunnel.md).

- The only source is the `DNSEndpoint` CRD. HTTPRoutes are not read, so tailnet-only hostnames never appear in public DNS one by one.
- `policy: sync` creates, updates and deletes, but only records whose TXT ownership record names owner `homeserver`. Records added by hand in Cloudflare are left alone.
- `--zone-id-filter` limits it to the zone in `${DNS_ZONE_ID}` from `cluster-settings`, and `domainFilters` to names under `${DOMAIN}`.
- `secret.sops.yaml` holds a Cloudflare API token with Zone:Read and DNS:Edit on that one zone. Edit it with `sops`.
- The CRDs come from the upstream repository at the controller's release tag, through the `external-dns-crds` Flux Kustomization, not from the chart.

## Checking

```sh
kubectl logs -n external-dns deploy/external-dns
kubectl get dnsendpoint -A
```

A healthy loop logs no errors and, when nothing changed, that all records are up to date.

## Upgrading

Bump the chart tag in `ocirepository.yaml`, the image tag and digest in `helmrelease.yaml`, and the CRD tag in `kubernetes/cluster/infrastructure.yaml` together.
