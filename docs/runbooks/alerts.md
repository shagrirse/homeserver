# Respond to alerts

Every alert rule in [`alerting/`](../../kubernetes/infrastructure/controllers/observability/alerting/) has a section here: what to do from a phone, what it means, what to check first, and the usual fix. Each message links to its section (`runbook_url`), which is on GitHub, so this page still opens when the cluster is down; a phone on the tailnet must disconnect first, because [its DNS runs on the Pi](tailnet-dns.md#when-the-pi-is-down). [ADR 0013](../adr/0013-alerting.md) records the design.

The commands need the cluster's kubeconfig, which `just kubeconfig` writes ([provision a node](provision-node.md)). Point `KUBECONFIG` at it, or pass `--kubeconfig`, before running any of them: a bare `kubectl` uses your default context, which may be another cluster.

## How alerts reach you

Grafana on the Pi evaluates the rules against VictoriaMetrics and sends them to a Telegram forum group through one bot:

| Severity | Topic | Grouping | Repeats | Overnight (22:00-08:00) |
| --- | --- | --- | --- | --- |
| Page (P1-P4) | Pages, with sound | one message per rule, listing every affected object, after 30 seconds | every 4 hours | sent, except P1, P4, and P3 for `flux-operator` and `kube-state-metrics` |
| Ticket (T1-T8), and P3 for a job no page or SLO reads | Tickets, silent | one message per alert | every 24 hours (T7 weekly) | held until 08:00 |
| `DatasourceError` and `DatasourceNoData` | Pages | one message | every 4 hours | sent |
| `NotificationsFailing` | Pages and Tickets | one message per integration | every 4 hours | sent |
| `Watchdog` | none: pings Grafana Cloud IRM | | every 2 to 3 minutes | sent |

A page is answered within 30 minutes while you are awake; overnight it is best effort. Grafana resends a page every 4 hours until it resolves or is silenced.

A message is headed by the rule's code, its severity and the alert name, such as **P2 page: TailnetRouteDown**. Below that it lists every alert with the date and time it started in Singapore time (SGT), followed by a **Runbook** link to the rule's section here, a **Triage** link to the [Triage dashboard](#triage-dashboard) for the alert's namespace or node (rules that name neither, and messages whose alerts name different ones, have none), a **Graph** link to the dashboard panel that shows the rule's own series, covering the hour before the alert started up to now (rules with no such panel have none), and a **Silence** link. The Silence link matches the one alert when the message holds one, and every alert of the rule (**Silence all**) when it holds several. When an alert resolves, a **resolved** message in the same topic says how long it lasted. A Datasource alert names the rule whose query failed and the last part of the error, and its Runbook link opens [DatasourceError](#datasourceerror).

Grafana, VictoriaMetrics and Alloy all run on the Pi, so the [Watchdog](#watchdog) pings Grafana Cloud IRM, outside the Pi. When no ping arrives for 10 minutes, IRM sends **Homeserver alerting has gone silent** through its own Telegram bot, then by email. That covers a dead Pi, a Grafana that does not start (a provisioning file it rejects stops it from starting), a stalled rule evaluation, missing telemetry and Telegram deliveries that keep failing.

## Triage dashboard

The Triage link opens Grafana's Triage dashboard with the alert's namespace or node selected, so the first checks run from a phone:

- Pods not Ready, with their node.
- Containers waiting, with the reason (`CrashLoopBackOff`, `ImagePullBackOff`, `CreateContainerConfigError`).
- The last termination reason of each container that restarted in the last 6 hours: `OOMKilled` means the memory limit is below the container's peak, `Error` a non-zero exit.
- Container restarts per 5 minutes, and the namespace's newest 200 log lines.
- The node's true conditions and its Ready history.

The dashboard needs Grafana and VictoriaMetrics. When they are down, use the commands in each section instead.

The dashboard and `kubectl get pods` show only pods that exist: a workload scaled to 0, or one whose pod was never created, leaves no row. The commands here list Deployments, StatefulSets and DaemonSets with the pods (`get deploy,sts,ds,pods`), whose READY column shows each workload's ready and desired replicas, so `0/0` or `0/1` stands out.

Grafana and the messages show Singapore time (SGT, UTC+8). Times written inside log lines, such as Pi-hole's, `kubectl` output and the nodes' journals, are UTC, 8 hours behind: a Pi-hole line stamped 13:48 UTC appears in the logs panel at 21:48.

## Everything is firing

Several rules firing at once usually share one cause. Check the shared parts in this order before working through the sections one by one:

1. Every [P2](#p2-tailnet-route-down) route at once, while the probes still run: Traefik, the wildcard certificate ([T4](#t4-certificate-expiring)) or the node behind them. `kubectl -n traefik get deploy,pods` and `kubectl get nodes`.
2. [P3](#p3-telemetry-missing) for every job, or a [DatasourceError](#datasourceerror): Alloy or VictoriaMetrics is down, so every other rule holds its last state. See [Observability stack down](#observability-stack-down).
3. Only the page from Grafana Cloud IRM: the Pi, Grafana or rule evaluation is down and no rule can fire, or Telegram delivery is failing. See [Watchdog](#watchdog).

## Silences

A message's **Silence** link opens Grafana's new-silence form with the matchers filled in: set the end time and save. To silence one of several alerts in a message, narrow the matchers there, for example by `instance`. Silence alerts before planned work that will trip them, such as a reboot ([kernel updates](kernel-updates.md)) or removing a scrape target. In Grafana, open Alerting, Silences, New silence, match on `alertname` or on the object's label (for example `node=pi`), and set an end time a little after the work should finish. Silences are stored on Grafana's volume, so they survive a Grafana restart or a node reboot. A silence that also matches the Watchdog (`severity=heartbeat`) stops its pings, and IRM pages 10 minutes later.

## Tests and drills

- Monthly: press Test on the `telegram-pages` and `telegram-tickets` contact points in Grafana (Alerting, Contact points) and confirm a message arrives in each topic. Then log in to Grafana Cloud and confirm that the integration's Heartbeat Settings shows a ping from the last few minutes.
- Quarterly, and before a new node or a public site goes live, run one drill per page and confirm the Telegram message arrives and its Runbook and Triage links open the right section and namespace:
  - P2 with DNS: scale Pi-hole to 0 replicas with the phone on the tailnet and its DNS override on. The page must arrive while the phone has no tailnet DNS.
  - P1: merge to `main` a change that makes one app's Kustomization fail to build (for example a missing file in its `kustomization.yaml`), then revert it. Outside quiet hours the page arrives about 15 minutes after Flux applies it.
  - P3 as a page: `kubectl -n observability scale deploy/kube-state-metrics --replicas=0`, wait for the page (about 5 minutes), then scale it back to 1. The HelmRelease does not correct the replica count, so it stays at 0 until you restore it.
  - P3 as a ticket, outside quiet hours: the same with `kubectl -n external-dns scale deploy/external-dns`; the alert arrives in the Tickets topic.
  - `DatasourceError`: `kubectl -n observability scale sts/victoria-metrics-victoria-metrics-single-server --replicas=0`, wait for the page, then scale it back to 1. Alerts that hold their last state resume once VictoriaMetrics is back. The Watchdog's pings stop meanwhile, so IRM pages too if this takes longer than about 10 minutes.
  - P4, outside quiet hours: on a cluster with an agent node, stop `k3s-agent` on it.
  - Watchdog: `kubectl -n observability scale deploy/grafana --replicas=0`, and merge nothing meanwhile, since a Helm upgrade can restore the replica. IRM's Telegram message and email arrive 10 to 13 minutes after the last ping. Scale it back to 1: the IRM alert resolves.
  - `NotificationsFailing`, started at least an hour before quiet hours: merge a change that sets `TELEGRAM_TICKETS_TOPIC_ID` to a numeric ID that does not exist (a non-numeric one stops Grafana from starting). Once Grafana is Ready, trigger a ticket with the external-dns drill above. `NotificationsFailing` arrives in the Pages topic, and IRM pages 16 to 19 minutes after the first failed message. Scale external-dns back to 1 and revert the change: once Grafana is Ready, pings resume within about 10 minutes and the IRM alert resolves.

## P1: Flux Kustomization not Ready

From the phone: if no [P2](#p2-tailnet-route-down) fired, every app still serves. The Graph link opens the Flux dashboard's table of resources that are not Ready, whose `reason` column says why; the fix needs a PR, so it can wait for the laptop.

A Flux Kustomization that is not suspended has not been Ready for 15 minutes, so changes merged to `main` are not reaching the cluster, or a release failed and rolled back. Muted 22:00-08:00: if apps still serve, it can wait for the morning, and [P2](#p2-tailnet-route-down) pages for anything users notice.

First checks: the Graph link's table names the failing resources and their reason. On the laptop:

```sh
flux get kustomizations -A
flux get helmreleases -A
kubectl -n flux-system describe kustomization <name>
```

Usual fix: the Ready condition's message names the failing object. A build or validation error needs a fix PR (`just validate` reproduces most of them locally). A HelmRelease that failed its upgrade shows the reason in `flux get helmreleases`; fix the values in a PR. A dependency that is not Ready (`dependsOn`) clears once the dependency does. See [maintain Flux](maintain-flux.md) for the Flux installation itself.

## P2: Tailnet route down

From the phone: open the route yourself to confirm it is down for you too. For `pihole-dns`, turn off Override DNS servers in the Tailscale admin console, so tailnet devices resolve names through their own DNS until Pi-hole answers ([tailnet DNS](tailnet-dns.md)). Anything else needs the laptop; if it has to wait, silence the route so it stops repeating every 4 hours.

A blackbox probe has failed every attempt for over 3 minutes: three consecutive failures (90 seconds), held for 2 minutes. The alert keeps firing for 5 minutes after the probes pass, so a flapping route stays one alert. `instance` names the target: an HTTPRoute hostname, probed over HTTPS through Traefik's Service, the Gateway and the wildcard certificate, or Pi-hole's DNS Service, which is the tailnet's only nameserver ([ADR 0016](../adr/0016-pihole-tailnet-dns.md)). `namespace` names the namespace of the app behind the route. Several routes failing together arrive as one message and usually share a cause: Traefik, the certificate or the node.

First checks: the Triage link shows the app's pods that are not Ready, why its containers are waiting or last exited, its restarts and its logs. The Graph link opens the probe panel over the hour before the alert, showing when the target started failing. On the laptop:

```sh
kubectl get pods -A -o wide | grep -v Running
kubectl -n traefik get deploy,pods
kubectl get httproutes -A
kubectl -n <app namespace> get deploy,sts,ds,pods
kubectl -n <app namespace> logs deploy/<app> --tail=100
```

Usual fix: an app pod not Ready (look at its events and logs), or Traefik down ([P1](#p1-flux-kustomization-not-ready) or [T6](#t6-container-crash-looping) usually fire too). For `pihole-dns`, Pi-hole's liveness probe asks FTL for a name every 20 seconds and restarts the container after three failures, so by the time this pages a restart has already been tried. Either the restarts do not help (Triage shows the restarts and the last termination reason; the logs show why FTL stops), or FTL answers inside the pod but not through the Service: check that `kubectl -n pihole get endpointslices -l kubernetes.io/service-name=pihole-dns` lists the pod's address as ready.

## P3: Telemetry missing

From the phone: if no [P2](#p2-tailnet-route-down) fired, users are not affected, but the rules that read this job are blind until it returns. The Triage link shows whether the job's pods run; silence the job until you reach the laptop.

A scrape job has a target that has been down for 5 minutes, or a job that had samples in the last day has none now. Every other rule needs this telemetry, so alerts that depend on the job hold their last state until it returns. It pages for the jobs that pages and SLOs read (`integrations/*`, `flux-operator`, `kube-state-metrics`, `grafana`). `flux-operator` and `kube-state-metrics` feed only P1, P4 and tickets, so like those their page is held 22:00-08:00. For any other job it arrives in the Tickets topic, also held overnight.

First checks: the `job` label names the scrape job, and `namespace` its namespace where the scrape sets one. The Triage link opens that namespace, or `observability` for the jobs that have none (`integrations/unix`, `cadvisor`, `flux`); for `flux`, select `flux-system` there. Blackbox jobs carry their app's namespace. On the Node dashboard, "Scrape targets down" counts the targets with `up == 0`; the query `up == 0` in Explore lists them. A job with no samples at all appears in neither, only in the alert.

```sh
kubectl -n observability get deploy,sts,ds,pods
kubectl -n observability logs ds/alloy --tail=100
kubectl -n <namespace of the job> get deploy,sts,ds,pods
```

Usual fix: the target's pod is crash looping or gone (fix the workload), or Alloy is stalled ([Observability stack down](#observability-stack-down)). A job removed on purpose, such as an app taken out of the cluster, fires this for a day and then resolves on its own, though nothing recovered: silence it on `job` for 24 hours. A job that stops for longer than a day drops out of the rule the same way. If every job fires at once, or a [DatasourceError](#datasourceerror) names this rule, see [Observability stack down](#observability-stack-down).

## P4: Node not Ready

From the phone: if no [P2](#p2-tailnet-route-down) fired, the routes still serve. The Triage link shows the node's conditions and when it stopped reporting Ready. Silence the node until you reach the laptop or the mini PC.

A node has not reported Ready for 5 minutes: its kubelet stopped, it lost its network, or it is down. Pods on it stop serving and are rescheduled only if they can run elsewhere. Because the Pi is also the control plane, P4 can only report other nodes; a dead Pi stops all alerting, and Grafana Cloud IRM pages instead ([Watchdog](#watchdog)). Muted 22:00-08:00 like [P1](#p1-flux-kustomization-not-ready): [P2](#p2-tailnet-route-down) pages for any route the node served, so every route on a worker needs a blackbox probe target.

First checks:

```sh
kubectl get nodes -o wide
kubectl describe node <node>
tailscale ping <node>
```

Usual fix: for the worker VM see the [worker VM runbook](worker-vm.md); restart `k3s-agent`, or the VM, from the mini PC. A node that is back but NotReady usually shows the reason in its conditions (disk or memory pressure, network plugin not ready).

## T1: SLO slow burn

SLO 3 (tailnet routes, from the probes) or SLO 4 (no Flux Kustomization failing) spent more than 10% of its 28-day error budget in the last 3 days, and is still burning over the last 6 hours. The `slo` label names it (`tailnet-routes` or `flux-ready`).

First checks: the SLO dashboard shows the SLI per sample and the burn rates. For `tailnet-routes`, the probe panels show which target fails; for `flux-ready`, the Flux dashboard's Not Ready table shows which Kustomization is failing; only Ready=False for a reason other than DependencyNotReady counts.

Usual fix: find and fix the repeated cause (a flapping app, a slow node, a release that keeps failing). If the budget runs out, [T7](#t7-slo-budget-exhausted) fires and [ADR 0011](../adr/0011-slo-targets.md)'s policy applies.

The SLIs are recorded by Grafana on the Pi, so time when the Pi, Grafana or VictoriaMetrics is down has no samples and counts as good. Neither SLO sees a Pi outage.

## T2: Node disk filling

A node filesystem has been more than 80% full for 15 minutes. local-path PVCs live on the root filesystem and do not enforce their sizes, so this is the limit for every volume on the node.

First checks: the Node dashboard's "Disk used by mount". On the node:

```sh
sudo du -xh --max-depth=2 /var/lib | sort -h | tail
sudo k3s crictl images
sudo journalctl --disk-usage
```

Usual fix: prune unused images (`sudo k3s crictl rmi --prune`), shrink a store that outgrew its budget ([T5](#t5-observability-storage-over-budget)), or move the workload to the worker.

## T3: Node memory pressure

Tasks on a node waited on memory (PSI "some") more than 10% of the time over 15 minutes, for 15 minutes. Normal running stays under 3%. The node is reclaiming page cache or swapping, and everything on it slows down.

First checks: the Node dashboard's "Memory used" and the pod memory panel, and major page faults per container:

```promql
topk(5, sum by (namespace, pod) (rate(container_memory_failures_total{failure_type="pgmajfault", scope="container"}[5m])))
```

Usual fix: a container sized too small for its page cache rereads its files from disk (see the Alloy memory notes in the [observability README](../../kubernetes/infrastructure/controllers/observability/README.md)); raise its limit. A new workload that pushes the node over: lower its limit, or move it to the worker.

## T4: Certificate expiring

A cert-manager Certificate (the wildcard certificate in `traefik`) expires in less than 14 days. cert-manager renews 30 days before expiry, so renewal has been failing for over two weeks.

First checks: the Triage link opens `cert-manager`, whose logs show why renewal fails. On the laptop:

```sh
kubectl get certificates -A
kubectl -n traefik describe certificate wildcard
kubectl get certificaterequests,orders,challenges -A
kubectl -n cert-manager logs deploy/cert-manager --tail=100
```

Usual fix: the DNS-01 challenge failing, usually the Cloudflare API token (revoked, or missing the zone permission). Replace the token in SOPS ([secrets runbook](secrets.md)); cert-manager retries on its own.

## T5: Observability storage over budget

VictoriaMetrics or VictoriaLogs (`store` label) holds more than 80% of the size its PVC claims, for an hour. local-path does not enforce the claim, so the store would keep growing into the root filesystem that every volume shares.

First checks: `vm_data_size_bytes` or `vl_data_size_bytes` over the last weeks, and for VictoriaMetrics the series count (`vm_cache_entries{type="storage/hour_metric_ids"}`) and the newest high-cardinality metrics (VictoriaMetrics' `/api/v1/status/tsdb`).

Usual fix: a cardinality blowup from a new scrape (drop the offending labels or families in Alloy), or a retention that no longer fits; lower the retention or raise the claim in a PR, keeping [T2](#t2-node-disk-filling)'s root disk in view.

## T6: Container crash looping

A container has been in `CrashLoopBackOff` for 15 minutes: it keeps exiting and Kubernetes keeps backing off its restarts.

First checks: the Triage link shows the container's waiting and last termination reasons, its restarts and its logs. On the laptop:

```sh
kubectl -n <namespace> describe pod <pod>
kubectl -n <namespace> logs <pod> -c <container> --previous
```

Usual fix: `OOMKilled` in the last state means the memory limit is too small for the container's peak, including page cache; raise it from measured usage. A configuration error in the previous logs needs a fix PR. A dependency that is down (database, DNS) clears once it is back.

## T7: SLO budget exhausted

An SLO's error ratio over the last 28 days is above 1%: its whole error budget is spent. By [ADR 0011](../adr/0011-slo-targets.md), new apps and infrastructure experiments pause until the SLO recovers.

First checks: the SLO dashboard's budget panel and SLI history show when the budget went. [T1](#t1-slo-slow-burn) usually fired before.

Usual fix: work on the causes T1 pointed to. The ticket repeats weekly rather than daily. It resolves once the 28-day window no longer holds enough bad samples; until then, only reliability work merges.

## T8: external-dns sync stale

external-dns has not completed a sync with Cloudflare for over an hour, for 15 minutes. It syncs every minute, so records declared in git (`DNSEndpoint`s) are no longer reconciled. Records it skips because another owner holds them are not caught by this rule: external-dns skips them silently on every sync. Public hostnames are checked end to end by Synthetic Monitoring.

First checks: the Triage link opens `external-dns`, whose logs show the failing Cloudflare call. On the laptop:

```sh
kubectl -n external-dns get deploy,pods
kubectl -n external-dns logs deploy/external-dns --tail=100
kubectl get dnsendpoints -A
```

Usual fix: a revoked or narrowed Cloudflare API token (403 in the logs): replace it in SOPS. Cloudflare rate limits or an outage clear on their own.

## Watchdog

Grafana Cloud IRM sent **Homeserver alerting has gone silent**: no ping from the Pi's Watchdog for 10 minutes. Until pings resume, assume no other alert arrives. The pings stop when the Pi or Grafana is down, when node metrics no longer reach Grafana's rules, or while Telegram deliveries keep failing.

From the phone, connected to Tailscale (reconnect it if you disconnected to open this page; the page stays readable while it is loaded):

1. Grafana does not load: look at the Pi in the Tailscale app.
   - Not connected: the Pi or its network is down. Wait a few minutes in case it is rebooting (a reboot that takes longer than 10 minutes also pages, and resolves by itself), then check its power and network. Until it is back, disconnect the phone from the tailnet to get [DNS](tailnet-dns.md#when-the-pi-is-down) back.
   - Connected: Grafana or the cluster is down. Use the commands below on the laptop.
2. Grafana loads: open Alerting, Alert rules, and look at the Watchdog.
   - Normal, and [NotificationsFailing](#notificationsfailing) is Firing: Telegram refuses messages. Follow that section.
   - Normal otherwise: telemetry is missing. Not evaluated in the last few minutes: Grafana's rule evaluation has stalled. For both, see [Observability stack down](#observability-stack-down).
   - Firing: the pings do not arrive. The Alerting, Contact points page shows the last delivery error of `irm-heartbeat`. Check that no silence matches the Watchdog, that the Pi reaches the internet, and that the [heartbeat URL](grafana-cloud.md#reading-the-heartbeat-url) is right.

On the laptop:

```sh
kubectl get nodes
kubectl -n observability get deploy,sts,ds,pods
kubectl -n observability logs deploy/grafana --tail=100
```

A provisioning file or a setting that Grafana rejects stops it from starting, and its log names the cause.

When pings resume, IRM resolves its alert within a few minutes and its Telegram message changes to **Homeserver alerting is back**.

## DatasourceError

Grafana could not run a rule's query. Only [P3](#p3-telemetry-missing) asks for this alert, since every other rule holds its last state, so it means Grafana cannot query VictoriaMetrics at all and every rule is blind until it answers. The message names the rule and the end of the error.

From the phone: the Triage link opens `observability`. Its panels query the same VictoriaMetrics, so errors or no data there confirm it is down; the fix needs the laptop.

First checks and usual fix: [Observability stack down](#observability-stack-down).

No rule asks for `DatasourceNoData`. Its route catches a rule added without a `noDataState` of its own, which then needs one.

## Observability stack down

Alloy, VictoriaMetrics or Grafana is down or stalled: [P3](#p3-telemetry-missing) fires for every job, a [DatasourceError](#datasourceerror) arrives, or Grafana Cloud IRM pages because the [Watchdog](#watchdog) went silent. Every other rule holds its last state until telemetry returns. Users are not affected unless a [P2](#p2-tailnet-route-down) fired too.

First checks: the Triage dashboard on `observability`, while Grafana and VictoriaMetrics answer. On the laptop:

```sh
kubectl -n observability get deploy,sts,ds,pods
kubectl -n observability logs ds/alloy --tail=100
kubectl -n observability logs sts/victoria-metrics-victoria-metrics-single-server --tail=100
kubectl -n observability logs deploy/grafana --tail=100
```

Usual fix: a pod crash looping or `OOMKilled` (its last termination reason): raise its memory limit from measured usage, see the Alloy memory notes in the [observability README](../../kubernetes/infrastructure/controllers/observability/README.md). A VictoriaMetrics pod that stays Pending usually waits for its volume or for memory on the Pi. Alerts that held their last state resume once VictoriaMetrics answers again.

## NotificationsFailing

Grafana gave up delivering notifications to an integration (`integration` label, such as `telegram`) in the last 10 minutes, after its retries. Alerts routed there are not reaching you.

First checks: Grafana's Alerting, Contact points page shows the last delivery error for each contact point, and Grafana's logs show the response:

```sh
kubectl -n observability logs deploy/grafana | grep -i "notify"
```

Usual fix: a revoked bot token (401), a chat ID that changed when the group was upgraded (400 "chat not found"), or a deleted topic (400 "message thread not found"). Update the value in `secret-alerting.sops.env` with `sops` ([secrets runbook](secrets.md)); once Flux applies the change, the generated Secret's new name rolls Grafana. A malformed value, such as a non-numeric chat or topic ID, stops Grafana from starting, so check afterwards that Grafana is up and, within about 10 minutes, that the [Watchdog](#watchdog) is firing again. This alert goes to both topics, so a failure in one topic arrives in the other.

A delivery that keeps failing, even in one topic, also stops the [Watchdog](#watchdog)'s pings, so Grafana Cloud IRM pages 16 to 19 minutes after the first failure. Fix it promptly: until then, IRM sends no second page if the Pi goes down too. A revoked token shows only when Grafana has something to send; the monthly [test](#tests-and-drills) covers the quiet case.
