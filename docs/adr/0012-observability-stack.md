# 0012. Observability stack: Alloy into VictoriaMetrics, VictoriaLogs and Grafana

- Status: Accepted
- Date: 2026-11-21

## Context

The platform layer is live and [0011](0011-slo-targets.md) defines four SLOs that need measuring: per-route request success and latency, Flux readiness, and a full-path probe of each public hostname. The node is one Pi 5 with 8 GB, every image must be arm64 and digest-pinned, and the stack is maintained by one person, so component count and RAM matter.

## Decision

- Grafana Alloy runs as one DaemonSet: Prometheus-style scraping with ServiceMonitor/PodMonitor discovery, node metrics through its embedded unix exporter, and log collection forwarded to VictoriaLogs over the Loki protocol. It accepts OTLP for future app tracing.
- VictoriaMetrics single-node stores metrics with 30-day retention; VictoriaLogs stores logs with 14-day retention. Both are capped by container limits and VictoriaMetrics' `memory.allowedPercent`, since its default reserves 60% of node RAM.
- Grafana serves dashboards and, per [0013](0013-alerting.md), alerting.
- kube-state-metrics supplies cluster object metrics. SLO 4 is measured from the Flux Operator's `flux_resource_info`, which reports the Ready and suspended state of every Flux resource; the controllers' `gotk_*` metrics add reconcile durations.
- Each public hostname is probed by Grafana Synthetic Monitoring hosted probes from outside the tailnet, exercising DNS, Cloudflare edge, tunnel, Traefik and the app.
- The stack lives in `kubernetes/infrastructure/controllers/observability/` with requests and limits on every component.

## Alternatives considered

- **vmagent + Vector**: comparable RAM, but vmagent has no native ServiceMonitor discovery without an operator, so scrape configs would be hand-maintained per app. Promtail, the other usual log agent, is deprecated.
- **In-cluster blackbox_exporter for the public path**: no external account, but the probe shares the home uplink, so an ISP outage blinds the probe and the site together.
- **Prometheus + Loki**: a heavier TSDB and log store for the same job, on a node where RAM is the scarcest resource.

## Consequences

- The stack's memory limits on the Pi add up to about 2.7 GiB of its 8 GB, with Alloy's 1 GiB the largest share (see the [observability README](../../kubernetes/infrastructure/controllers/observability/README.md) for why); Alloy takes the same again on each other node.
- Apps self-declare their scrape endpoints through ServiceMonitor CRDs and are picked up without agent changes.
- Self-hosted alerting dies with the node; the hosted probe carries the external, node-independent signal.
