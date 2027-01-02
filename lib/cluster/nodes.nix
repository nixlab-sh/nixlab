# Your nodes (vars.nix nodes) and the questions every part of nixlab asks
# about them: the masters, which one is which, finding a node by name, and
# its address. Pure: each takes the settings (vars) it reads.
{ lib }:

rec {
  all = vars: lib.attrValues (vars.nodes or { });

  # The masters, by hostname.
  masters = vars: lib.sortOn (n: n.hostname) (lib.filter (n: n.master or false) (all vars));

  # The masters' keys in nodes.
  masterKeys = vars: lib.attrNames (lib.filterAttrs (_: n: n.master or false) (vars.nodes or { }));

  # The first master by hostname: where the services of a lab without
  # Kubernetes live (the gateway, the VPN, monitoring) and where native
  # catalog apps run by default. null without masters.
  firstMaster =
    vars:
    let
      ms = masters vars;
    in
    if ms == [ ] then null else lib.head ms;

  # The master that starts the cluster (k3s): the one with clusterInit, else
  # the first by hostname. null without masters.
  primaryMaster =
    vars:
    let
      ms = masters vars;
    in
    if ms == [ ] then null else lib.findFirst (n: n.clusterInit or false) (lib.head ms) ms;

  # A node by hostname; null if there's none.
  byHostname = vars: hostname: lib.findFirst (n: n.hostname == hostname) null (all vars);

  # A node named in a setting (nas.node, ups.node, tailscale.routers, ...):
  # by its key in nodes or by its hostname; null if there's none.
  byRef =
    vars: ref:
    if ref == null then null else (vars.nodes or { }).${toString ref} or (byHostname vars ref);
  isNode = vars: ref: byRef vars ref != null;

  # Your hosts (vars.nix hosts): Linux machines nixlab doesn't own, which
  # run only native apps (modules/hosts). A host by its key or hostname;
  # null if there's none.
  hosts = vars: lib.attrValues (vars.hosts or { });
  hostByHostname = vars: hostname: lib.findFirst (h: h.hostname == hostname) null (hosts vars);
  hostByRef =
    vars: ref:
    if ref == null then null else (vars.hosts or { }).${toString ref} or (hostByHostname vars ref);
  # Where a native app runs (its node, by hostname): a node, else a host;
  # null if neither.
  machineByHostname =
    vars: hostname:
    let
      n = byHostname vars hostname;
    in
    if n != null then n else hostByHostname vars hostname;

  # The nightly upgrade's order (autoUpgrade): the masters first, then the
  # others, by hostname.
  upgradeOrder =
    vars:
    lib.sort (a: b: if a.master != b.master then a.master else a.hostname < b.hostname) (all vars);
  # When the node at this position (from 0) of upgradeOrder starts its
  # nightly upgrade: autoUpgrade.time + position × spacingMinutes, in
  # minutes after midnight (past midnight wraps around).
  upgradeStart =
    vars: position:
    lib.mod (minutesOf vars.autoUpgrade.time + position * vars.autoUpgrade.spacingMinutes) (24 * 60);
  # A time of day, "HH:MM", in minutes after midnight.
  minutesOf =
    t:
    let
      p = map lib.toIntBase10 (lib.splitString ":" t);
    in
    builtins.elemAt p 0 * 60 + builtins.elemAt p 1;

  # The layers of a node's OS nixlab owns (modules/os/): whether it
  # partitions its disk at install and sets up its boot loader (ownsDisks),
  # and whether it wipes its root at every boot (wipesOnBoot). The node's
  # own setting (nodes.<name>.ownsDisks, .wipesOnBoot), else the lab's
  # (os.*). Takes the typed settings.
  osLayers = vars: n: lib.mapAttrs (k: v: if (n.${k} or null) == null then v else n.${k}) vars.os;

  # The file every node nixlab installed has (os.ownsDisks): nixlab install
  # erases a disk with partitions on it only on a machine that has it, or
  # with --wipe.
  installedMarker = "/etc/nixlab/installed";

  # An encrypted node's boot stage SSH host key's public half (remote
  # unlock), kept in the repository next to its hardware config
  # (hosts/<hostname>/) by nixlab install: nixlab unlock gives the disk's
  # passphrase to that key only.
  bootHostKeyFile = "initrd-ssh-host-key.pub";

  # How your machine reaches a node over SSH: its address, else its mDNS name.
  sshAddress = n: n.address or "${n.hostname}.local";

  # How a node (by hostname `self`) reaches another: itself on localhost,
  # another at its address (else its hostname).
  addressFrom = self: n: if n.hostname == self then "127.0.0.1" else n.address or n.hostname;
}
