# 0017. Worker node in a KVM VM on the mini PC

- Status: Accepted
- Date: 2026-12-07

## Context

The Pi 5 (8 GB) runs the platform: Traefik, cert-manager, cloudflared, the
observability stack, Pi-hole and Flux, and has little memory left for
heavier apps such as websites or CI runners. A Minisforum AI X1 Pro (Ryzen AI
9 HX 470, 48 GB, one 256 GB NVMe) adds capacity, but it is also a personal
Ubuntu Desktop machine used for light gaming and reached over
Sunshine/Moonlight. Rebooting or using the desktop must never take down tailnet
DNS, ingress, Flux or observability, and the desktop stays out of this repo.

## Decision

- The mini PC runs a k3s **agent** in a KVM VM, `worker1`. The Pi stays the
  single k3s server ([0001](0001-k3s-on-raspberry-pi.md)).
- The VM has 24 GiB of memory and 16 vCPUs confined to the 8 Zen 5c cores,
  leaving the Zen 5 cores to the desktop. Its disk is a 100 GiB raw file on
  the host NVMe, fully preallocated so the desktop filling its disk cannot
  pause the VM. A virtio NIC on a host bridge puts it on the LAN. The host is
  set up by hand from [worker-vm.md](../runbooks/worker-vm.md).
- Node traffic runs over the tailnet: every node registers with its Tailscale
  address as `node-ip` and runs flannel VXLAN over `tailscale0`. ufw already
  allows all traffic on `tailscale0`, addresses are stable without DHCP
  reservations, and traffic between nodes is encrypted. Nodes do not use
  tailnet DNS, so agents join the server at its Tailscale address, read
  with the Tailscale CLI, rather than its tailnet name. k3s's `--vpn-auth`
  Tailscale integration is not used; the `tailscale` role already manages
  Tailscale and plain flannel over `tailscale0` needs no subnet routes.
- The worker is opt-in: it registers with taint
  `homeserver/pool=apps:NoSchedule` and label `homeserver/pool=apps`.
  Workloads run there only with a toleration and a `nodeSelector` for the
  label. The app template includes both; platform services and k3s's own
  components stay on the Pi.
- ServiceLB runs only on nodes labelled
  `svccontroller.k3s.cattle.io/enablelb=true`, which is the Pi, so DNS and
  ingress ports are bound only on the Pi, the node tailnet DNS and the
  wildcard record point to.
- Agents join with the server token, which Ansible reads from the server
  when it provisions an agent, so it is never kept in git. k3s's separate
  agent token (`agent-token`) cannot be added to this server: with the
  embedded SQLite datastore, k3s saves its bootstrap data only when the
  cluster is created. Setting the agent token later rewrites the server's
  credentials file, which then no longer matches the datastore, and k3s
  refuses to start on its next restart.
- Alloy tolerates the taint and runs clustered, so each scrape target is
  collected once across its pods. Ownership is spread by hash, not by node,
  so the worker's pod can own targets on the Pi. While the worker is down,
  those targets go unscraped until its peer leaves the cluster and the Pi's
  pod takes them over.

## Alternatives considered

- **k3s agent directly on the desktop OS:** all 48 GB shared dynamically, but
  Ansible would own the personal machine's SSH, firewall and updates, and CI
  jobs would run on the personal OS.
- **Control plane on the mini PC, Pi as worker:** every desktop reboot would
  take down the whole cluster, and it needs a cluster rebuild.
- **Node traffic over the LAN:** needs DHCP reservations and ufw rules for
  VXLAN and the kubelet between nodes, and sends it unencrypted.
- **Platform services pinned to the Pi by node selectors:** every existing
  and future platform manifest would need one, and a missed one drifts onto
  a node that reboots with the desktop.
- **A dedicated agent token:** keeps the server token, which can read the
  cluster's bootstrap data with its CA keys, off agents. It needs a cluster
  rebuilt with the agent token set from the start, or embedded etcd as the
  datastore, which costs the Pi memory and steady disk writes.

## Consequences

- k3s on each node starts only once `tailscale0` has its address. Its unit
  orders after `tailscaled` and restarts until Tailscale is up, so a
  Tailscale failure at boot keeps the node's k3s down, including the
  public site on the Pi.
- Each agent holds the server token, so whoever controls a worker can read
  the cluster's bootstrap data, CA keys included, from the server.
- The worker goes `NotReady` while the desktop reboots. That is expected and
  does not page; SLOs and alerts stay as in
  [0011](0011-slo-targets.md) and [0013](0013-alerting.md).
- The VM costs a few percent of CPU, a fixed memory split, and no GPU or NPU
  for cluster workloads.
- Images that run on the worker need an amd64 variant, and DaemonSets a
  multi-arch index digest.
- A PVC on the worker can only be mounted there, so the PVC backup job of
  [0014](0014-backups.md) needs the worker toleration for it.
- Reopen this if the worker needs a GPU, if a second server is wanted, or if
  the desktop and the node need to be separate machines.
