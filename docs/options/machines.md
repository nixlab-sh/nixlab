# Machines and access

Who you are on the nodes, the lab's people, which machines make up the lab, and how they're kept up to date. All of these go in `vars.nix`.

<!-- Generated from modules/vars/options.nix (nix build .#options-doc): don't edit by hand. -->

<a id="username"></a>
- **`username`**: Your Linux user on every node.
  <br>*string*
<a id="timeZone"></a>
- **`timeZone`**: The lab's time zone: every node's (schedules follow it), and every app's that takes one. apps.&lt;name&gt;.timeZone for one app.
  <br>*time zone (Region/City like "Europe/Berlin", or UTC: timedatectl list-timezones lists them)*, default `"UTC"`
<a id="clusterSshKey"></a>
- **`clusterSshKey`**: The SSH public key that may log in to every node.
  <br>*string*
<a id="profile"></a>
- **`profile`**: "cluster" (several machines) or "single" (everything on one machine: no Longhorn, MetalLB or Argo CD by default).
  <br>*one of "cluster", "single"*, default `"cluster"`

<a id="users"></a>
## `users`

The lab's people, by name (lowercase letters, digits and -): single sign-on makes their accounts, apps without it get one each where their entry maps it, and the VPN's devices and the NAS's shares name them. Passwords are never here: each is generated into your secrets. Removing a user disables their accounts, never deletes them. Docs: People. More in the [guide](../people.md).

<a id="users.<name>.admin"></a>
- **`users.<name>.admin`**: An admin: in the admins group single sign-on gives apps, let in by the login in front of the web UIs, and an admin in the apps that make accounts (docs/people.md).
  <br>*boolean*, default `false`
<a id="users.<name>.displayName"></a>
- **`users.<name>.displayName`**: Their name, as apps show it.
  <br>*string*
<a id="users.<name>.email"></a>
- **`users.<name>.email`**: Their email: what single sign-on gives apps (the email claim), and their account's in the apps that make one.
  <br>*string*
<a id="users.<name>.groups"></a>
- **`users.<name>.groups`**: Their groups, as single sign-on gives them to apps (the groups claim), for the providers that pass groups on (docs/people.md).
  <br>*list of string*, default `[ ]`
<a id="users.<name>.vpn"></a>
- **`users.<name>.vpn`**: Their VPN devices (WireGuard peers), by name: each name is the device's own, unique across users (nixlab add-wg-user &lt;device&gt; --user &lt;name&gt; adds one). Docs: WireGuard.
  <br>*attribute set of (submodule)*, default `{ }`
<a id="users.<name>.vpn.<name>.allowedIPs"></a>
- **`users.<name>.vpn.<name>.allowedIPs`**: What the device's client routes through the VPN (its config's AllowedIPs; docs: WireGuard, Choosing AllowedIPs).
  <br>*null or string*, default `null`
<a id="users.<name>.vpn.<name>.description"></a>
- **`users.<name>.vpn.<name>.description`**: A note on the device.
  <br>*null or string*, default `null`
<a id="users.<name>.vpn.<name>.enabled"></a>
- **`users.<name>.vpn.<name>.enabled`**: Let the device connect.
  <br>*boolean*, default `false`
<a id="users.<name>.vpn.<name>.group"></a>
- **`users.<name>.vpn.<name>.group`**: The device's VPN group: admin, family, friends, guests, or one of vpn.groups. Needed to connect.
  <br>*null or string*, default `null`
<a id="users.<name>.vpn.<name>.ip"></a>
- **`users.<name>.vpn.<name>.ip`**: The device's VPN address: .2 to .254 of vpn.subnet (the server is .1), one per device.
  <br>*string*
<a id="users.<name>.vpn.<name>.publicKeySecret"></a>
- **`users.<name>.vpn.<name>.publicKeySecret`**: The SOPS secret with the device's WireGuard public key (nixlab add-wg-user makes it). Needed to connect.
  <br>*null or string*, default `null`


<a id="nodes"></a>
## `nodes`

The machines, each one a node: one machine with profile = "single", otherwise masters and workers. More in the [guide](../adding-nodes.md).

<a id="nodes.<name>.address"></a>
- **`nodes.<name>.address`**: A fixed IP (DHCP reservation): deploys and joins without mDNS. Needed with profile = "single".
  <br>*null or IPv4 address (like 192.168.1.10)*, default `null`
<a id="nodes.<name>.clusterInit"></a>
- **`nodes.<name>.clusterInit`**: On one master of several: the one that has the cluster, which the others join (default: the first master by hostname).
  <br>*boolean*, default `false`
<a id="nodes.<name>.disk"></a>
- **`nodes.<name>.disk`**: The disk nixlab installs on (erased), e.g. /dev/nvme0n1. Needed unless ownsDisks is off (os.ownsDisks).
  <br>*null or device path (like /dev/sda or /dev/nvme0n1: lsblk lists them)*, default `null`
<a id="nodes.<name>.encrypt"></a>
- **`nodes.<name>.encrypt`**: Encrypt the disk, unlocked by the TPM (docs: Encryption at Rest). Only at install.
  <br>*boolean*, default `false`
<a id="nodes.<name>.hostname"></a>
- **`nodes.<name>.hostname`**: The node's hostname: hosts/&lt;hostname&gt;/hardware-configuration.nix.
  <br>*string*
<a id="nodes.<name>.master"></a>
- **`nodes.<name>.master`**: Runs the control plane (k3s server and etcd). One master, or three for high availability.
  <br>*boolean*, default `false`
<a id="nodes.<name>.ownsDisks"></a>
- **`nodes.<name>.ownsDisks`**: This node's os.ownsDisks (null: the lab's).
  <br>*null or boolean*, default `null`
<a id="nodes.<name>.system"></a>
- **`nodes.<name>.system`**: The node's platform (aarch64-linux for a Raspberry Pi 4/5).
  <br>*one of "x86_64-linux", "aarch64-linux"*, default `"x86_64-linux"`
<a id="nodes.<name>.tags"></a>
- **`nodes.<name>.tags`**: Colmena tags, for deploying to a group of nodes.
  <br>*list of string*, default `[ ]`
<a id="nodes.<name>.wakeOnLan"></a>
- **`nodes.<name>.wakeOnLan`**: Wake the node over the network after a power cut: its network card's interface and MAC address (docs: Power).
<a id="nodes.<name>.wakeOnLan.interface"></a>
- **`nodes.<name>.wakeOnLan.interface`**: The network card's interface on the node (ip link lists them), set up to wake on a packet.
  <br>*string*
<a id="nodes.<name>.wakeOnLan.mac"></a>
- **`nodes.<name>.wakeOnLan.mac`**: The network card's MAC address.
  <br>*MAC address (like aa:bb:cc:dd:ee:ff)*
<a id="nodes.<name>.wipesOnBoot"></a>
- **`nodes.<name>.wipesOnBoot`**: This node's os.wipesOnBoot (null: the lab's).
  <br>*null or boolean*, default `null`


<a id="os"></a>
## `os`

The layers of the nodes' OS nixlab owns: their disk layout and boot loader, and wiping the root at boot. Both off: nixlab inside a NixOS machine you already have, without repartitioning or wiping it. More in the [guide](../coming-from-nixos.md#use-nixlab-inside-your-existing-flake-or-machine).

<a id="os.ownsDisks"></a>
- **`os.ownsDisks`**: nixlab partitions and formats each node's disk (nodes.&lt;name&gt;.disk) when it installs it, and sets up its boot loader. false: the machine's own filesystems and boot loader stay as they are (its hardware-configuration.nix has them): nixlab install refuses such a node, you add nixlab to the NixOS it already runs. nodes.&lt;name&gt;.ownsDisks for one node.
  <br>*boolean*, default `true`
<a id="os.wipesOnBoot"></a>
- **`os.wipesOnBoot`**: The root is wiped at every boot, and only what nixlab keeps in /persist survives (impermanence). Needs ownsDisks (its disk layout). false: nothing is wiped, every path stays where it is (apps' data at the same paths). nodes.&lt;name&gt;.wipesOnBoot for one node.
  <br>*boolean*, default `true`


<a id="hosts"></a>
## `hosts`

Linux machines nixlab doesn't own (Ubuntu, Debian, ...): they run only native apps, through system-manager, beside what's already there; nixlab never touches their disks, users, SSH or firewall (docs: Running nixlab apps on Ubuntu, Debian and other Linux). More in the [guide](../other-linux-hosts.md).

<a id="hosts.<name>.address"></a>
- **`hosts.<name>.address`**: Its fixed IP (DHCP reservation): the lab's gateway reaches its apps there, and nixlab deploy-host reaches it over SSH.
  <br>*IPv4 address (like 192.168.1.30)*
<a id="hosts.<name>.hostname"></a>
- **`hosts.<name>.hostname`**: The host's hostname: an app runs there with apps.&lt;name&gt;.node set to it.
  <br>*string*
<a id="hosts.<name>.system"></a>
- **`hosts.<name>.system`**: The host's platform.
  <br>*one of "x86_64-linux", "aarch64-linux"*, default `"x86_64-linux"`
<a id="hosts.<name>.user"></a>
- **`hosts.<name>.user`**: Your user on it, for SSH (with sudo, for the activation). Default: username.
  <br>*null or string*, default `null`


<a id="diskEncryption"></a>
## `diskEncryption`

How encrypted disks (nodes.&lt;name&gt;.encrypt) are unlocked (docs: Encryption at Rest). More in the [guide](../encryption.md).

<a id="diskEncryption.remoteUnlock"></a>
- **`diskEncryption.remoteUnlock`**: SSH on port 2222 in the boot stage, to unlock by hand (nixlab unlock). false: at the console only.
  <br>*boolean*, default `true`
<a id="diskEncryption.tpm"></a>
- **`diskEncryption.tpm`**: The TPM unlocks the disk at boot (when the machine boots as it did at install). false: always unlock by hand.
  <br>*boolean*, default `true`


<a id="k3s"></a>
## `k3s`

k3s tuning (docs: Configuration, k3s). More in the [guide](../configuration.md#k3s).

<a id="k3s.deadNodeTolerationSeconds"></a>
- **`k3s.deadNodeTolerationSeconds`**: How long pods stay on a node that stopped answering before they're started elsewhere (Kubernetes' default: 300).
  <br>*unsigned integer (like 300)*, default `60`
<a id="k3s.leaderElection"></a>
- **`k3s.leaderElection`**: Longer control-plane leader election, for masters on slow disks: { } for the longer defaults.
<a id="k3s.leaderElection.leaseDuration"></a>
- **`k3s.leaderElection.leaseDuration`**: With k3s.leaderElection set (longer leader election for masters on slow disks; `{ }` takes these defaults): how long a leader's lease lasts (Kubernetes' default: 15s).
  <br>*string*, default `"60s"`
<a id="k3s.leaderElection.renewDeadline"></a>
- **`k3s.leaderElection.renewDeadline`**: How long the leader keeps trying to renew it before it steps down (Kubernetes' default: 10s); shorter than leaseDuration.
  <br>*string*, default `"40s"`
<a id="k3s.stableNodePasswords"></a>
- **`k3s.stableNodePasswords`**: Reinstalled workers rejoin with the same node password (new clusters only).
  <br>*boolean*, default `false`


<a id="autoUpgrade"></a>
## `autoUpgrade`

Upgrades of the nodes from gitRepository (docs: Updates). More in the [guide](../updates.md).

<a id="autoUpgrade.allowReboot"></a>
- **`autoUpgrade.allowReboot`**: nightly: a node whose upgrade changed its kernel or initrd reboots into it, inside rebootWindow. false: never; the node switches to the new system, and the new kernel runs from the next boot (yours).
  <br>*boolean*, default `true`
<a id="autoUpgrade.drainMinutes"></a>
- **`autoUpgrade.drainMinutes`**: nightly, with Kubernetes: how long a node may take to move its pods elsewhere before a reboot; if they haven't left by then, it doesn't reboot (the new system starts at its next boot).
  <br>*positive integer, meaning &gt;0*, default `15`
<a id="autoUpgrade.enable"></a>
- **`autoUpgrade.enable`**: Upgrade the nodes from main of gitRepository.
  <br>*boolean*, default `true`
<a id="autoUpgrade.imageSwitch"></a>
- **`autoUpgrade.imageSwitch`**: nightly, with Kubernetes: a node whose pod waits for a catalog app's NixOS image (built when the node switches: a newly enabled or changed app) switches to main by itself within a few minutes, without waiting for the night or for the nodes before it (but not while the rollout is held). It switches to all of main, not only the image: other pushed changes reach that node then too. It never reboots for it: a new kernel waits for the nightly reboot.
  <br>*boolean*, default `true`
<a id="autoUpgrade.mode"></a>
- **`autoUpgrade.mode`**: nightly: every node upgrades at night, one after another. continuous: every node deploys each new commit to main within a minute (comin), and stays on its last good system if a deploy fails.
  <br>*one of "nightly", "continuous"*, default `"nightly"`
<a id="autoUpgrade.pollSeconds"></a>
- **`autoUpgrade.pollSeconds`**: continuous: how often each node checks main for a new commit.
  <br>*positive integer, meaning &gt;0*, default `60`
<a id="autoUpgrade.rebootWindow"></a>
- **`autoUpgrade.rebootWindow`**: nightly, with allowReboot: when a node whose upgrade needs a reboot (a new kernel or initrd) may reboot, in the nodes' time zone (timeZone); with Kubernetes it drains itself first, only then. Outside the window the node neither switches nor reboots: the new system is installed for its next boot. An upgrade that needs no reboot switches whenever it runs. Strictly between lower and upper (a run at exactly lower is outside); across midnight when lower is later than upper (23:00 to 02:00). Set one of them and the other keeps its default.
<a id="autoUpgrade.rebootWindow.lower"></a>
- **`autoUpgrade.rebootWindow.lower`**: The window's start (a reboot comes after it).
  <br>*time of day, HH:MM (00:00 to 23:59)*, default `"03:00"`
<a id="autoUpgrade.rebootWindow.upper"></a>
- **`autoUpgrade.rebootWindow.upper`**: The window's end (a reboot comes before it). Not the same as lower.
  <br>*time of day, HH:MM (00:00 to 23:59)*, default `"06:00"`
<a id="autoUpgrade.spacingMinutes"></a>
- **`autoUpgrade.spacingMinutes`**: nightly: each next node starts this much after the one before it (masters first, then by hostname): the n-th node at time + (n-1) × spacingMinutes. With Kubernetes, a node also waits for the ones before it to be done (waitMinutes).
  <br>*unsigned integer, meaning &gt;=0*, default `15`
<a id="autoUpgrade.staggerSeconds"></a>
- **`autoUpgrade.staggerSeconds`**: continuous: each node deploys a new commit this much after the one before it, masters first (the nightly upgrade's order). 0: all at once.
  <br>*unsigned integer, meaning &gt;=0*, default `60`
<a id="autoUpgrade.time"></a>
- **`autoUpgrade.time`**: nightly: when the first node (a master) starts its upgrade, in the nodes' time zone (timeZone).
  <br>*time of day, HH:MM (00:00 to 23:59)*, default `"03:30"`
<a id="autoUpgrade.waitMinutes"></a>
- **`autoUpgrade.waitMinutes`**: nightly, with Kubernetes: how long a node waits for the nodes before it to finish upgrading and be Ready again; after that it skips the night.
  <br>*positive integer, meaning &gt;0*, default `120`


<a id="binaryCache"></a>
## `binaryCache`

A binary cache the nodes download their upgrades from, instead of building them (docs: Updates).

<a id="binaryCache.publicKey"></a>
- **`binaryCache.publicKey`**: The cache's signing key: nodes only trust what it signed.
  <br>*string*, default `""`
<a id="binaryCache.url"></a>
- **`binaryCache.url`**: The cache's URL (empty: off). CI can push the nodes' builds there (CACHIX_NODE_CACHE).
  <br>*string*, default `""`


