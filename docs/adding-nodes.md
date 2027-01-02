# Adding Nodes

From your workstation (any machine with Nix: Linux, macOS, or Windows with WSL), with one command per [node](./glossary.md#node). Nothing has to be done at the node's keyboard beyond booting a USB stick.

## The quick way

```bash
nixlab add-node box root@192.168.1.30            # a worker
nixlab add-node box root@192.168.1.30 --master --disk /dev/nvme0n1
```

`add-node` adds the node to `vars.nix` (with the address you reach it at as its fixed `address`, and `--disk`, `/dev/sda` unless you say: check it with `lsblk` first), then installs it like Step 3 below: boot the machine into any Linux with SSH first (Step 2). It's for a cluster: in a lab of one machine (`profile = "single"`) it refuses and points at `nixlab grow` ([below](#from-one-machine-to-a-cluster)). `--dry-run` shows the entry without changing anything. Once it's installed, it commits `vars.nix` and `hosts/<name>/` and pushes them (`--no-commit`: you do). The steps below are the same, by hand.

## Size follows vars.nix

Whether your lab is one machine or a cluster is three settings in `vars.nix`: `profile`, `kubernetes.enable` and `nodes`. Change them and push: the lab converges by itself, without reinstalling the machines that stay, and each app takes its data along through its [handover](./glossary.md#handover) (with [per-app backups](./backups.md#per-app-backups) to S3). A size controller on the first master orders the steps and holds when something can't come along: `nixlab status` (and `--json`: `size`) shows what it does, waits for or holds on, `nixlab doctor` says why it holds. `nixlab grow` and `nixlab shrink` are helpers that make the same change for you: they show the plan (`--dry-run`), what would block it, and commit and push once you say so.

What a push can't do, stated plainly:
- **a brand-new machine needs one install action:** the USB stick, or `nixlab add-node` (which also adds it to `nodes`). After that it joins by itself.
- **a machine that left can't power itself off:** it stops its k3s once it's out of the cluster (until its next boot); power it off or wipe it.
- **shrinking takes a while after the upgrade:** one push, but k3s stays on until every app is back with its data and the machines that left are drained out (minutes to hours, with the data's size), then turns off by itself.

## From one machine to a cluster

A lab on one machine (`profile = "single"`, with or without Kubernetes) grows into a cluster without reinstalling it. Change these lines and push:

```nix
# vars.nix
profile = "cluster";
kubernetes.enable = true;
nodes.box2 = { hostname = "box2"; master = false; disk = "/dev/sda"; address = "192.168.1.31"; };  # then install it
# and the cluster's service addresses: metallbPool, gateway.address, dns.address, vpn.address (below)
```

or let the helper make the change and install the new machine:

```bash
nixlab grow box2 root@192.168.1.31 --dry-run   # the plan, and what would block it
nixlab grow box2 root@192.168.1.31             # asks, commits and pushes, then add-node
```

At its next upgrade (tonight, or now: `nixlab upgrade`), your machine becomes the cluster's first master in place, keeping its disk and its data: k3s starts on it and founds the cluster with etcd (with Kubernetes already on, k3s moves its own state from SQLite to etcd itself), and MetalLB and Longhorn come on by the cluster's defaults. The new machine joins it by itself once it's installed (`nixlab add-node`, or [by hand](#step-2-boot-the-machine-into-any-linux-with-ssh)): its k3s keeps trying until the first master answers, and `nixlab status` says which machines in `nodes` haven't joined yet. The whole lab follows `kubernetes.enable`: every app without a `runtime` of its own moves onto Kubernetes (one you set `runtime = "native"` on stays on your machine), and each takes its data along through the handover: your machine hands it over through the app's per-app backups once the app has stopped there, and the app starts on Kubernetes only once its data is back. `nixlab status` shows each handover until it's done. VM-tested (`vm-grow`): an app's data written on one machine without Kubernetes, then that machine switched to the grown lab's system and nothing else done, a second machine joining by itself, and the app on Kubernetes with the same data.

Check before you push (`nixlab grow --dry-run` does, and refuses to make the change otherwise):
- **every app that moves can carry its data:** turn on [per-app backups to S3](./backups.md#per-app-backups) first (or keep that app native: `apps.<name>.runtime = "native"`); an app that can't carry its data to Kubernetes (its catalog page says why): keep it native, or let it start fresh there (`apps.<name>.fresh = true`). Without that, the app starts on Kubernetes without its data (its copy stays on your machine's disk);
- **every service has an address of its own:** on a cluster, the gateway, DNS and the VPN leave your machine's address for their own, from `metallbPool` (`gateway.address`, `dns.address`, `vpn.address`: `vars.nix` refuses to build without them). Once it's grown, point your router there: its DNS server, and the VPN's port forward.

With Kubernetes already on, apps' volumes stay on k3s' local storage until you move them to Longhorn: the `VolumeStorageClassChanged` alert lists them, and `nixlab restore --storage-class longhorn <app>` moves each one ([Command line](./cli.md)). That case (one machine already running Kubernetes, `profile = "single"` with `kubernetes.enable = true`) relies on k3s converting its own SQLite datastore to etcd when it restarts with `--cluster-init`, a k3s feature nixlab's VM tests don't exercise yet: `vm-grow` starts from one machine without Kubernetes. Take a backup first (`nixlab backup --all`).

## From a cluster to one machine

A cluster with Kubernetes becomes one machine without reinstalling the one that stays (the first master: the apps come back there). Write the lab as it ends, in one push:

```nix
# vars.nix
profile = "single";
kubernetes.enable = false;
kubernetes.retire = true;        # it was a cluster: hand the apps back first (remove once it's done)
nodes = { master = { ... }; };   # only the first master left (and hosts/<hostname>/ of the others gone)
```

or let the helper make that change:

```bash
nixlab shrink master --dry-run   # the plan, in order, and what would hold it
nixlab shrink master             # asks, commits and pushes
```

The build can't see where your apps' data is, so `kubernetes.retire = true` says the lab was a cluster. While that line is there (and only then: a lab that never was a cluster builds nothing of one), the lab is built twice: as written, and as its **last cluster step** (`size-transition`, a specialisation of the system: the same lab as a cluster, k3s on). CI renders that step for the cluster while it lasts. The machine picks one at every switch and boot from its live state: while its k3s still holds the cluster, the last cluster step; once that's done, the lab as written, for good. From its next upgrade (`nixlab status` shows each step):
1. **k3s stays on**, and every app without a `runtime` of its own leaves Kubernetes for the first master, natively, each with its data through the handover: a Job on Kubernetes hands the volume over through the app's per-app backups, and the machine restores it before the app starts there. So the data on Longhorn (or k3s' local storage) comes back to the machine's own disk through the handover, not by moving the volumes.
2. **once every app runs there with its data**, the machines no longer in `nodes` leave the cluster, one at a time: cordoned, their Longhorn replicas moved to the other nodes first (the volumes healthy again), drained, a master taken out of etcd, then each stops its own k3s and is deleted from the cluster.
3. **then Kubernetes turns off on the first master** (k3s, Longhorn, MetalLB, Argo CD and the cluster's etcd; their state stays on its disk, unused) and it switches to the lab as written: one machine. The gateway, DNS and the VPN come back on its own address: point your router there. Later upgrades go straight there.
4. **yours:** power the machines that left off, or wipe them, and once `nixlab status` says the shrink finished, remove `kubernetes.retire = true` (`nixlab doctor --fix` does, asking first): from then on the lab carries nothing of the cluster, and CI stops rendering it.

It holds in place, nothing moved (the machine runs the last cluster step with k3s, the apps and the other machines where they are), and `nixlab status` and `nixlab doctor` say why, when: an app can't run without Kubernetes (turn it off), an app would leave its data behind (no per-app backups to S3; or one that can't carry it: start it fresh natively with `apps.<name>.fresh = true`), an app is set to `runtime = "kubernetes"`, or the first master has no fixed `address`. Fix that in `vars.nix` and push: it goes on by itself. Later on it waits rather than half-doing a step: a handover that failed, a machine that won't drain (a PodDisruptionBudget) or a down machine whose Longhorn volumes have no healthy replica elsewhere hold it there, said in `nixlab status`. Without `kubernetes.retire`, turning Kubernetes off while k3s still holds an app's data is refused on the machine before it switches, and `nixlab doctor` tells you to add the line: no data is left behind either way. With it, the lab's settings must still evaluate as the cluster it was (`vars.nix` says what doesn't). Your own apps (`nixlab.app`, charts) on Kubernetes aren't the catalog's: switch each to `runtime = "native"` with a `node` first. What only the cluster kept (Longhorn's own backups, monitoring's history) isn't carried. VM-tested (`vm-shrink`), by switching the first master to the system that one `vars.nix` change evaluates to and nothing else: an app's data written on Kubernetes; an app set to Kubernetes holding it with the reason; then the lab as written going through its last cluster step by itself, the app back on the first master with its data, the other machine drained out (stopping its own k3s), Kubernetes off and the lab as written for good.

Taking out a machine while keeping the cluster is the same: remove it from `nodes` and push, and the size controller drains it out (Longhorn's replicas first; without Longhorn, a volume on its own disk holds it). `nixlab remove-node` does it at once from your machine.

## Step 1: Add the node to vars.nix

Open `vars.nix` and add an entry under `nodes`:

```nix
# vars.nix
nodes = {
  master = { ... }; # existing master

  worker1 = {
    hostname = "worker1"; # must match hosts/<hostname>/ directory
    master = false; # true on an odd number of nodes, e.g. 1 or 3 (see configuration: High availability)
    address = "192.168.1.21"; # optional, recommended: fixed IP, no mDNS needed
    disk = "/dev/sda"; # verify with lsblk on the target
    tags = [
      "homelab"
      "worker"
      "worker1"
    ];
  };
};
```

To check the disk device (from step 2's live system, or over SSH):

```bash
lsblk -d -o NAME,SIZE,MODEL
```

Pick the device you want to install to. The entire disk will be wiped.

## Step 2: Boot the machine into any Linux with SSH

**No USB stick:** run `nixlab netboot` on a Linux machine on the same network (it needs sudo, and UDP 67, 69, 4011 and TCP 64172 open in its firewall), and set the new machine to boot from the network (PXE, in its firmware's boot menu). It comes up as `nixlab-installer`, reachable over SSH with your cluster key at its DHCP address or `nixlab-installer.local`; go on with Step 3. Your router keeps handing out addresses: `netboot` only answers network boot requests.

Otherwise, any Linux with SSH as root (or as a user with sudo) works:
- **the NixOS installer ISO** (minimal is enough): after booting, run `passwd` to set a root password, or add your key to `/root/.ssh/authorized_keys`;
- **an Ubuntu (or other) live USB**: install and start `openssh-server`, set a password;
- **an existing Linux install** on the machine, which is wiped.

Note the machine's IP address (`ip -4 addr`). Give it a DHCP reservation and put it in `address` (step 1).

Some machines need a different route: Intel mini PCs often hang when `install` switches them into the installer (kexec), and machines with no system need the USB stick or network boot. See [Installing on Difficult Hardware](./hardware-quirks.md).

## Step 3: Install

From your repo, on your workstation:

```bash
nixlab install worker1 root@192.168.1.21
```

It asks you to type the node's name (the disk is erased), then, with [nixos-anywhere](https://github.com/nix-community/nixos-anywhere):
1. switches the machine into a NixOS installer if it isn't one (kexec; not on some Intel mini PCs, see [Difficult Hardware](./hardware-quirks.md#machines-where-kexec-doesnt-work-intel-mini-pcs));
2. reads its hardware config into `hosts/worker1/hardware-configuration.nix` (when the repo has none);
3. partitions the disk with disko (GPT, LVM, btrfs) and installs the node's configuration;
4. copies your age key to `/persist/etc/sops-nix/keys.txt`, so the node decrypts its secrets from the first boot;
5. for a node with `encrypt = true`: encrypts the disk and enrolls the machine's TPM to unlock it ([Encryption at Rest](./encryption.md));
6. reboots it into nixlab;
7. commits the new hardware config (with the node's entry in `vars.nix`, if that isn't committed yet) and pushes it.

Options: `-i ~/.ssh/key` (another SSH key), `--build-on remote` (build on the machine itself; automatic when your workstation can't build Linux systems, e.g. macOS), `--dry-run` (show what would run), `--no-commit` (leave the commit to you, to review it first). Anything else goes to nixos-anywhere.

## Step 4: Verify

SSH into the new node:

```bash
ssh -i ~/.ssh/nixlab-cluster <username>@<hostname>.local
```

Check it joined the k3s cluster:

```bash
# From the master node
sudo k3s kubectl get nodes
```

The new node should appear with status `Ready` within a minute or two of booting. k3s agent derives the master's address from the compiled-in `serverAddr` - no manual configuration on the worker is needed.

If the node is a worker, Longhorn will automatically pick it up for replica scheduling once the Longhorn manager pod starts on the new node.

## Day to day

```bash
nixlab status     # every node, the apps, certificates, backups, volumes: one screen
nixlab upgrade    # the nightly upgrade, now: one node at a time, masters first
nixlab upgrade box
nixlab doctor     # checks keys, secrets, the config and the machines, with fixes
```

`upgrade` waits for each node to be Ready again before the next; nodes build `main` of your repo, so push first. A node with `wakeOnLan` that's asleep is woken first, by `status`, `upgrade` and `logs` alike. `doctor` changes nothing; `doctor --fix` makes the fixes it knows itself.

To **replace** a machine with a new one under the same name, see [Reinstalling a node](#reinstalling-a-node) (the new machine takes the old one's place). To move the **whole [lab](./glossary.md#lab)** to new hardware, see [Migrating](./migrate.md).

## Reinstalling a node

To reinstall a running node from scratch (e.g. to turn on [encryption](./encryption.md), or to start clean), with nobody at the machine:

```bash
nixlab reinstall worker1
```

It reboots the node into a NixOS installer put on its own disk (booted once through GRUB, a real reboot, so it works where [kexec doesn't](./hardware-quirks.md#machines-where-kexec-doesnt-work-intel-mini-pcs)), installs it like `install` does, waits for it to rejoin, and tells Longhorn to forget the node's old disk so replicas rebuild onto the new one (`nixlab longhorn-reset-node` on a master, which you can also run by hand). The node's pods move to the other nodes meanwhile. If anything goes wrong before the disk is erased, the installer reboots back into the node's normal system by itself within 15 minutes.

It won't reinstall the **only master** unless you ask: that starts a new, empty cluster.

```bash
nixlab reinstall master1 --new-cluster
```

With [per-app backups](./backups.md#per-app-backups) on, it backs every volume up (and the databases, freshly dumped) right before, reinstalls the master, lets the workers join the new cluster, waits for Argo CD to bring the [apps](./glossary.md#app) back, and restores every volume as it was before the reinstall. Expect your services to be down for up to an hour. Without per-app backups, the apps come back empty.

`install` itself can't reinstall a running node: nixlab nodes have kexec disabled on purpose (`security.protectKernelImage`), and it checks this and stops before touching anything.

## Replacing a node with another machine

When a node dies, or you swap it for new hardware:

```bash
nixlab replace-node worker1 worker2 root@192.168.1.41
```

1. It drains the old node (from another master), so its pods move elsewhere.
2. It turns its entry in `vars.nix` into the new machine's: same role, tags and disk (or `--disk`), with the new address.
3. It installs the new machine like `add-node`, commits `vars.nix` and `hosts/<new>/` and pushes them, and waits for it to be Ready (`--no-wait` skips that).
4. It removes the old node from the cluster, and has Longhorn forget its disk.

`--dry-run` lists the steps without changing anything. The lab's only master can't be replaced this way, because there'd be no cluster left to move the work to: use `nixlab reinstall --new-cluster`, and restore your apps from backups.

## Subsequent deploys

After the initial install, a node picks up your pushed changes at its nightly upgrade. To deploy them now:

```bash
nixlab upgrade              # every node, one at a time, masters first
nixlab upgrade <hostname>   # only that node
```

Each node builds `main` of your repository, so push first. With continuous deploys it asks comin to fetch `main` now and waits until comin has deployed it; with `autoUpgrade.enable = false` the node switches to `main` without a reboot. To try a change on a node before pushing it, `colmena apply --on <hostname>` (in `nix develop`) builds your working tree on your machine and deploys that; the next upgrade puts the node back on `main`.

## Removing a node

```bash
nixlab remove-node worker1
nixlab remove-node worker1 --poweroff   # and power it off
```

It shows what it will do and asks you to type the node's name (`--yes` doesn't ask, `--dry-run` only shows the steps). Then, from another master:

1. It cordons the node. With Longhorn, the node's replicas move to the other nodes first, so every volume keeps its copies.
2. It drains the node: its pods move elsewhere. Evictions respect PodDisruptionBudgets. With Longhorn, it waits until every volume is healthy again.
3. It deletes the node from the cluster (and from Longhorn) and stops k3s on it. For a master, it first checks that the node has left etcd: etcd's member list on another master must be one shorter. If deleting the node didn't remove its member, it removes it with `etcdctl member remove` and says so. Then it waits until the API is healthy.
4. It removes the node's entry from `vars.nix` and its `hosts/<hostname>/`, then commits and pushes that (`--no-commit`: you do). The other nodes drop it from their `/etc/hosts` at their next upgrade (`nixlab upgrade` does it now).

If a step fails (a drain blocked by a PodDisruptionBudget, Longhorn taking longer than an hour), it stops there. The node stays cordoned, and running the command again goes on from where it stopped. A node that's already down is deleted only if every Longhorn volume still has a healthy replica on another node; otherwise it tells you which volumes would be lost.

It refuses, before changing anything:
- **the last master**: the cluster lives on its masters. To start over use `nixlab reinstall --new-cluster`; to move it to new hardware, `nixlab replace-node`;
- **a master that would leave an even number of masters**: etcd needs a majority of masters up, so 2 masters survive no more failures than 1. Remove two (`nixlab remove-node master2 master3`), or use `replace-node`. Only the end result has to be an odd number. Several masters always leave one at a time, each while all the others are still up: etcd needs a majority of its current members to remove one;
- **a node your settings still name** (`apps.<name>.node`, `gateway.node`, ...), with the lines to change, and a node still running apps [natively](./glossary.md#native) or (without Kubernetes) a [core service](./glossary.md#core-service). Their data is on it: move them first.

## Turning workers into masters

```bash
nixlab promote worker1 worker2
```

Masters come in odd numbers, so from one master you promote two workers (three to five: two more). It sets `master = true` on them in `vars.nix`, and `clusterInit = true` on the master the cluster grew from, then commits and pushes. Then it upgrades the masters, and for each worker in turn: drains it, deletes it from the cluster, upgrades it (it rejoins as a master), waits until it's a Ready control-plane node, and restarts Longhorn on it and waits for the volumes to be healthy before the next. If it stops, running it again goes on from there. See [High availability](./configuration.md#high-availability).
