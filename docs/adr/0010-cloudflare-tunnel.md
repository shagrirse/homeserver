# 0010. Public access through a Cloudflare Tunnel, with DNS records in git

- Status: Accepted
- Date: 2026-11-21
- Amended: 2026-12-11 (DNS records declared in git and reconciled by external-dns)

## Context

Some hostnames need to be reachable from the internet, while the router keeps zero port forwards and everything else stays tailnet-only. DNS is on Cloudflare, and `*.<domain>` points at the node's tailnet address. Every change to what the cluster exposes, including the DNS records that make it reachable, should be a reviewed change in git. The real domain stays out of git and out of public CI output.

## Decision

- cloudflared runs in the cluster and connects out to Cloudflare over a named, locally managed tunnel.
- Its ingress rules live in git as the allow list of public hostnames, ending in a catch-all 404. Each rule forwards to Traefik's Service on 443 and verifies the wildcard certificate.
- The tunnel credentials are a SOPS Secret, and the tunnel ID is in `cluster-settings`.
- DNS records are `DNSEndpoint` objects in git that say `${DOMAIN}`, filled in by Flux from `cluster-settings`. external-dns, running in the cluster, reconciles them into the Cloudflare zone.
- The tailnet wildcard `*.<domain>` is a `DNSEndpoint` beside the Gateway. A public hostname gets a proxied `CNAME` to the tunnel in a `DNSEndpoint` beside the ingress rules, added in the same change, which overrides the wildcard for that name.
- external-dns reads only `DNSEndpoint` objects, is limited to the one zone, and changes only records its TXT ownership records mark as its own, so records made by hand are left alone.
- Zone settings, the API tokens and the tunnel itself are created once by hand.

## Alternatives considered

- **Tunnel configured in the Cloudflare dashboard** (token-run): fewer moving parts, but what is public would live outside git and could change without review.
- **OpenTofu for the tunnel, its routes and DNS**: covers zone settings and tokens too, but needs remote state and a CI runner, and every plan would print the domain into public Actions logs and PR comments unless masking caught each occurrence.
- **external-dns reading HTTPRoutes**: no separate record manifests, but every tailnet-only hostname would be listed in public DNS, which the wildcard avoids.
- **Records created by hand in Cloudflare**: no controller to run, but DNS could drift from git without review, and publishing a hostname needs a dashboard step.
- **Port forwarding to Traefik**: exposes the home IP and needs open ports.

## Consequences

- Publishing a hostname is one PR: the ingress rule, its HTTPRoute and its CNAME.
- external-dns is one more small pod on the Pi. If it is down, existing records keep working and changes wait.
- Moving to another domain means updating `DOMAIN`, `DNS_ZONE_ID` and both zone-scoped API tokens; the records follow, and those left in the old zone are not cleaned up.
- Public requests reach Traefik from the cloudflared pod; the client IP is in the `CF-Connecting-IP` header.
- Requests through the tunnel pass Cloudflare's edge, so its WAF and Access can be put in front of a hostname without cluster changes.
- Zone settings stay outside git. Bringing them under OpenTofu would reopen how the domain is kept out of public CI output.
