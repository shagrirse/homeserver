# Worker VM

The k3s agent `worker1` runs in a KVM VM on the mini PC (Ryzen AI 9 HX 470,
48 GB), which is also a personal Ubuntu Desktop 26.04 machine. The VM gets
24 GiB of memory, the 8 Zen 5c cores (16 threads) and a 100 GiB disk, and sits
on the LAN through a bridge. The desktop host itself is not managed by
Ansible; this runbook covers the host setup the VM needs. See
[ADR 0017](../adr/0017-worker-vm.md) for the design.

Inside the VM everything is provisioned like the Pi, see
[provision-node.md](provision-node.md).

## Host preparation

1. BIOS: enable SVM (AMD virtualization) and set the restore-on-AC-power-loss
   option to Power On, so the host and the VM come back after a power cut.
2. Install the virtualization packages and allow your user to manage VMs
   (log out and in afterwards):

   ```sh
   sudo apt install -y qemu-system-x86 libvirt-daemon-system virtinst
   sudo usermod -aG libvirt,kvm "$USER"
   grep -c svm /proc/cpuinfo   # non-zero
   ```

3. Keep the host awake. A sleeping host is a sleeping node:

   ```sh
   sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
   ```

   Also set Settings, Power, Automatic Suspend to Off.

4. Shut the VM down cleanly with the host instead of saving its memory to
   disk. A saved 24 GiB memory image would fill the boot disk on every host
   reboot and resume the node with a stale clock. In
   `/etc/default/libvirt-guests` set:

   ```sh
   ON_BOOT=ignore          # autostart starts the VM
   ON_SHUTDOWN=shutdown
   SHUTDOWN_TIMEOUT=120
   ```

   and check `systemctl is-enabled libvirt-guests` reports `enabled`.

5. Create the bridge `br0` on the Ethernet port, so the VM is a normal machine
   on the LAN. Wi-Fi cannot be bridged, so the host must be wired. The bridge
   takes over the port's MAC address, so a DHCP reservation for the host
   keeps working:

   ```sh
   nmcli device status                       # note the Ethernet device, e.g. enp1s0
   ETH=enp1s0
   MAC=$(cat /sys/class/net/$ETH/address)
   OLD=$(nmcli -g GENERAL.CONNECTION device show $ETH)
   sudo nmcli connection add type bridge ifname br0 con-name br0 \
     bridge.stp no ethernet.cloned-mac-address "$MAC"
   sudo nmcli connection add type bridge-slave ifname $ETH master br0 con-name br0-port
   if [ -n "$OLD" ]; then
     sudo nmcli connection modify "$OLD" connection.autoconnect no
     sudo nmcli connection down "$OLD"
   fi
   sudo nmcli connection up br0-port
   sudo nmcli connection up br0
   ip -br addr show br0                      # the host's address is now on br0
   ```

   Run this from a local session or over Wi-Fi or Tailscale: the wired
   connection drops for a few seconds while `br0` takes over. `OLD` is empty
   when the port never had a wired profile.

## Picking the cores

```sh
lscpu -e=CPU,CORE,MAXMHZ
```

The HX 470 has 4 Zen 5 and 8 Zen 5c cores. The 16 logical CPUs with the lower
`MAXMHZ` are the Zen 5c threads; they become the VM's `cpuset`, written as
ranges such as `4-11,16-23`. The Zen 5 cores stay with the desktop.

## Creating the VM

```sh
cd /var/lib/libvirt/images
sudo wget https://cloud-images.ubuntu.com/releases/26.04/release/ubuntu-26.04-server-cloudimg-amd64.img
sudo wget https://cloud-images.ubuntu.com/releases/26.04/release/SHA256SUMS
sha256sum -c --ignore-missing SHA256SUMS   # the image reports OK
sudo qemu-img convert -f qcow2 -O raw ubuntu-26.04-server-cloudimg-amd64.img worker1.raw
sudo qemu-img resize -f raw worker1.raw 100G
sudo fallocate -l 100G worker1.raw
```

`fallocate` reserves all 100 GiB up front. A sparse file would grow on
demand, and if the desktop filled the disk first, the VM would be paused for
lack of space. The disk is attached with `discard=ignore` so the guest's TRIM
does not release the reservation.

Copy `provision/cloud-init/user-data.example.yaml` to
`/var/lib/libvirt/images/worker1-user-data.yaml`, set `hostname: worker1` and
your SSH public key.

The VM keeps a fixed MAC address, so a rebuilt VM gets the same DHCP
reservation. Pick one once and keep it next to the inventory, for example
`printf '52:54:00:%02x:%02x:%02x\n' $((RANDOM%256)) $((RANDOM%256)) $((RANDOM%256))`,
and reserve an address for it in the router's DHCP settings. Then:

```sh
CPUS=4-11,16-23           # the Zen 5c threads from lscpu
VM_MAC=52:54:00:00:00:00  # the VM's fixed MAC
sudo virt-install \
  --name worker1 \
  --memory 24576 \
  --vcpus 16,sockets=1,cores=8,threads=2,cpuset=$CPUS \
  --cpu host-passthrough \
  --osinfo ubuntu26.04 \
  --disk path=/var/lib/libvirt/images/worker1.raw,format=raw,bus=virtio,cache=none,io=native,discard=ignore \
  --network bridge=br0,model=virtio,mac=$VM_MAC \
  --import \
  --cloud-init user-data=/var/lib/libvirt/images/worker1-user-data.yaml \
  --graphics none --noautoconsole \
  --autostart
```

If the local osinfo database does not know `ubuntu26.04`
(`osinfo-query os | grep ubuntu`), use `--osinfo linux2024`.

Find its LAN address and check SSH. `domifaddr` only answers once the host
has exchanged traffic with the VM; the router's DHCP lease list shows it too.

```sh
sudo virsh domifaddr worker1 --source arp
ssh ubuntu@<address>
```

`sudo virsh console worker1` reaches the serial console (leave with `Ctrl+]`).

## Joining the cluster

1. The server must already run with its agent token and tailnet node address,
   see [Server networking](provision-node.md#server-networking).
2. Add `worker1` under `k3s_agent` in `provision/inventory.yml`, as in
   `provision/inventory.example.yml`, with its reserved LAN address.
3. Create a Tailscale auth key and put it in the secrets file with
   `sops provision/secrets.sops.yaml` (the key the Pi joined with was used
   once).
4. Provision it:

   ```sh
   just provision-check --limit worker1
   just provision --limit worker1
   ```

5. Disable key expiry for `homeserver-worker1` in the Tailscale admin console.
6. Check the node:

   ```sh
   kubectl get nodes -o wide          # worker1 Ready, INTERNAL-IP a tailnet address
   kubectl describe node worker1 | grep -E 'Taints|homeserver/pool'
   ```

## Rebuilding the VM

Volumes on the worker live in the VM's disk and are lost; restore them from
backups ([ADR 0014](../adr/0014-backups.md)).

```sh
kubectl drain worker1 --ignore-daemonsets --delete-emptydir-data
kubectl delete node worker1
sudo virsh destroy worker1
sudo virsh undefine worker1 --remove-all-storage
```

Remove `homeserver-worker1` in the Tailscale admin console and forget its SSH
host key (`ssh-keygen -R <address>`), then follow
[Creating the VM](#creating-the-vm) and
[Joining the cluster](#joining-the-cluster).

## Moving the disk

The disk is one file. To move it to a larger drive:

```sh
sudo virsh shutdown worker1
sudo cp --sparse=never /var/lib/libvirt/images/worker1.raw <new path>/worker1.raw
sudo virsh edit worker1   # point <source file=...> at the new path
sudo virsh start worker1
```
