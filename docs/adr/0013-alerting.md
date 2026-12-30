# 0013. Alerting: SLO burn rates and hard-down pages to Telegram

- Status: Accepted
- Date: 2026-11-21
- Amended: 2026-12-13 (rule set, delivery, no-data handling, watchdog, delivery health, error budget visibility and response expectation), 2026-12-31 (external heartbeat)

## Context

[0011](0011-slo-targets.md) sets four SLOs with 28-day windows. A solo operator tolerates almost no alert noise, and most routes see traffic too low for error-rate statistics to be meaningful, so alerts must derive from SLO burn rates and hard-down detection rather than static thresholds.

There is one responder and no escalation path. Every rule other than the public site's runs on the Pi it watches, so a dead Pi or a broken alert pipeline silences them all, and only something outside the Pi can report it.

## Decision

- Grafana Alerting runs in the self-hosted Grafana against VictoriaMetrics. Rules, contact points, policies and templates are provisioned from files in git, applied by Flux.
- Pages go to Telegram:
  - public site hard down (3 consecutive Synthetic Monitoring probe failures, fired from Grafana Cloud so it survives a dead node) and public site fast burn (2% of budget in 1 h, multiwindow), once a site is published;
  - P1: any Kustomization not Ready for 15 minutes;
  - P2: a tailnet route or tailnet DNS hard down (3 consecutive blackbox probe failures held for 2 minutes, so a self-healing blip does not page);
  - P3: telemetry missing: a scrape target down, or a scrape job gone, for 5 minutes. It pages only for jobs that pages and SLOs read; for any other job it is delivered as a ticket. For flux-operator and kube-state-metrics, which feed only P1, P4 and tickets, it is held overnight like P1 and P4;
  - P4: a node not Ready for 5 minutes.
- Tickets go to Telegram too, but are never urgent: T1 slow burn on SLO 3 and SLO 4 (10% of budget in 3 days, confirmed over 6 hours), T2 node disk over 80%, T3 memory pressure (PSI), T4 wildcard certificate expiring within 14 days, T5 VictoriaMetrics or VictoriaLogs data over 80% of its PVC claim, T6 a container in CrashLoopBackOff for 15 minutes, T7 an SLO's 28-day budget exhausted, and T8 external-dns not synced for an hour. Backup job failures and the public slow burns join them once backups and a public site exist.
- Delivery: one Telegram bot and forum group, with a Pages topic and a Tickets topic. Pages are grouped per rule, so one outage arrives as one message listing every affected object, and repeat every 4 hours. Tickets arrive once per alert and repeat daily, T7 weekly. A quiet-hours mute timing (22:00-08:00) holds tickets, P1, P4 and P3 for the exporters that feed only them until the morning: a Kustomization that failed or a worker node that is down while apps still serve needs no action at night, and P2 pages for anything users notice. Overnight, only P2, P3 for the jobs that P2, the SLOs and the delivery rule read, Datasource alerts and delivery failures sound. Pages notify with sound and tickets arrive silently, so the topic alone tells urgency. Each message names the rule's code and severity, lists every alert with its start date and time in Singapore time, the zone Grafana's dashboards also use while stored data stays UTC, and links the rule's runbook section, a triage dashboard filtered to the alert's namespace or node where it names one, the dashboard panel that shows the rule's series over the alert's time range where one exists, and a silence for the alert or, when the message holds several, for the rule; a resolved message says how long each alert lasted.
- Response: pages are answered within 30 minutes while the operator is awake; overnight response is best effort.
- No data: symptom rules hold their last state while their telemetry is missing, instead of raising DatasourceNoData alerts that no route expects. P3 and the watchdog report missing telemetry; a query that cannot reach VictoriaMetrics at all pages through an explicit route for Grafana's DatasourceError alerts.
- Watchdog: an always-firing rule on `sum(up{job="integrations/unix"}) > 0` that pings a Grafana Cloud IRM heartbeat every 2 to 3 minutes ([0019](0019-grafana-cloud-as-code.md)). It resolves on missing data or query errors, so a ping proves that telemetry flows from Alloy through VictoriaMetrics to rule evaluation, and it also resolves while Telegram deliveries fail for two 6-minute windows in a row. After 10 minutes without a ping, IRM pages through its own Telegram bot, then by email.
- Delivery health: a rule on Grafana's `grafana_alerting_notifications_failed_total` catches a revoked bot token, a changed chat ID or a deleted topic, and is delivered to both topics. It leaves out webhooks, because IRM notices missing pings itself. The operator also presses Test on both contact points monthly.
- Error budget visibility: recording rules write the SLO 3 and SLO 4 SLIs every 5 minutes. Budget and burn rate divide the bad samples by the window's full sample count, so a window that holds only a few samples does not read as a burn. An SLO dashboard shows each budget's 28-day remainder and burn rates for [0011](0011-slo-targets.md)'s monthly review. T7 makes "an exhausted budget pauses new apps" visible.
- Runbooks: [alerts](../runbooks/alerts.md) has one section per rule, which starts with what to do from a phone. Each rule links to its section on GitHub, which opens while the tailnet is down, and where a panel shows its series, to that panel. The first checks that metrics and logs can answer (pods not Ready, waiting and termination reasons, restarts, logs, node conditions) are panels on one Triage dashboard, which the message opens with the alert's namespace or node, so they run from a phone; each section keeps the equivalent commands for when Grafana is down. Procedures that several alerts share, such as the observability stack being down, have one section that the others link to.
- Alert state history goes to VictoriaMetrics (`GRAFANA_ALERTS`), not Grafana's SQLite database.
- Low-traffic routes get no error-rate alerts; consecutive probe failures replace statistics where samples are too small.
- Synthetic Monitoring checks are configured in the Grafana Cloud console.

## Alternatives considered

- **vmalert + Alertmanager**: matches VictoriaMetrics natively, but adds two components for no gain at one-person scale.
- **Static thresholds** on error counts: noisy at low traffic, the exact failure mode the burn-rate approach removes.
- **Email**: works from both Grafanas, but push notifications are the point of a pager.
- **Restart counts instead of CrashLoopBackOff**: restarts that heal themselves are not worth a ticket.
- **A watchdog on `vector(1)`**: proves only that Grafana's scheduler runs, not that telemetry arrives.

## Consequences

- Pages are rare and each one names a user-facing failure or missing telemetry.
- Planned reboots page unless silenced first; [kernel updates](../runbooks/kernel-updates.md) starts with a silence, and silences survive the reboot on Grafana's volume.
- The tailnet probes call Services inside the cluster, so the ServiceLB hop to the tailnet address is not covered ([0016](0016-pihole-tailnet-dns.md)).
- P4 reports only nodes other than the Pi. A dead Pi, a Grafana that does not start or a stalled rule evaluation pages through IRM 10 to 13 minutes after the last ping. A reboot that takes that long pages too.
- The SLIs are recorded on the Pi, so time when the Pi, Grafana or VictoriaMetrics is down has no samples and does not count against SLO 3 or SLO 4.
- External-dns records that another owner holds are skipped silently on every sync, so T8 does not catch ownership conflicts. Synthetic Monitoring covers public hostnames end to end.
- NotificationsFailing is itself delivered through Telegram, so a failure in one topic is reported in the other, and any delivery that keeps failing also pages through IRM 16 to 19 minutes after the first failure. The failure count has no topic label, so one broken topic does this as well, and a Pi that dies meanwhile sends no second page. A broken token goes unnoticed while Grafana has nothing to send, which the monthly Test covers.
- Alert rules change through PRs, so alert changes are reviewed like code.
