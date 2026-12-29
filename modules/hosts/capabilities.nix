# What a host (vars.nix hosts: a Linux machine nixlab doesn't own, such as
# Ubuntu or Debian) gives nixlab, as data: one entry per capability, read
# by the refusals (./options.nix for the settings, modules/k8s/native-apps.nix
# for each app, ./lift.nix for an app's NixOS form) and the docs' table
# (docs/other-linux-hosts.md; tests/unit/hosts.nix checks the table names
# every capability).
#
#   title   what it's called in messages and the docs
#   works   true: a host has it; false: refused there, with `fix`
#   what    what it is (works = true), or why not (works = false), one line
#   fix     works = false: what to do instead
#   uses    works = false, optional: settings -> [ setting ]: what in
#           vars.nix asks for it on a host (each one refused, with `fix`)
{ lib }:

let
  # Settings that name a machine, by its key in nodes or its hostname.
  naming =
    settings: names:
    lib.filter (
      s:
      let
        v = lib.attrByPath (lib.splitString "." s) null settings;
      in
      v != null && isHost settings v
    ) names;
  isHost =
    settings: ref:
    (settings.hosts or { }) ? ${toString ref}
    || lib.any (h: h.hostname == ref) (lib.attrValues (settings.hosts or { }));
in
{
  nixosApps = {
    title = "Native apps";
    works = true;
    what = "an app's NixOS form (runtime = \"native\", its node the host's hostname): the systemd units, users, groups, tmpfiles rules, /etc files and packages it adds over a bare NixOS, activated by system-manager next to the host's own";
  };
  routes = {
    title = "Routes";
    works = true;
    what = "the lab's gateway (on a NixOS node, or Kubernetes) serves an app on a host at https://<app>.<domain>, from the host's address and the app's port, with the same exposure levels";
  };

  podmanApps = {
    title = "Container apps";
    works = false;
    what = "an app without a NixOS form runs its image under Podman, which nixlab sets up only on its NixOS nodes so far";
    fix = "run it on a NixOS node, or use an app with a NixOS form";
  };
  secrets = {
    title = "Secrets";
    works = false;
    what = "an app's Secrets (secretEnv, secretFiles) come from sops-nix on a NixOS node; a host doesn't decrypt them yet";
    fix = "run it on a NixOS node";
  };
  nas = {
    title = "Data on the NAS";
    works = false;
    what = "stateOn = \"nas\" mounts the NAS over NFS, from a NixOS node's configuration";
    fix = "keep its data on the host (stateOn = \"node\"), or run it on a NixOS node";
  };
  backups = {
    title = "Per-app backups";
    works = false;
    what = "backups.apps backs up native apps' data on NixOS nodes only: an app on a host isn't backed up by nixlab";
    fix = "back the host's data up yourself (its paths are the app's state), or run it on a NixOS node";
  };
  nixosOnly = {
    title = "NixOS-only parts";
    works = false;
    what = "what an app's NixOS form needs beyond units and files: activation scripts, setuid wrappers";
    fix = "run it on a NixOS node";
  };
  kubernetes = {
    title = "Kubernetes";
    works = false;
    what = "a host never joins the cluster: no k3s, no pods, no NixOS images";
    fix = "set apps.<name>.runtime = \"native\" for an app on a host, or run it on a node";
    uses =
      settings:
      lib.mapAttrsToList (n: _: "apps.${n}.node") (
        lib.filterAttrs (
          _: a:
          a != null
          && (a.enable or false)
          && (a.node or null) != null
          && isHost settings a.node
          && (
            (a.runtime or null) == "kubernetes"
            || ((a.runtime or null) == null && (settings.kubernetes.enable or false))
          )
        ) (settings.apps or { })
      );
  };
  core = {
    title = "Core services";
    works = false;
    what = "the gateway, DNS, the VPN, monitoring, the NAS, the UPS watch and Tailscale run on NixOS nodes only";
    fix = "name a node instead";
    uses =
      settings:
      naming settings [
        "gateway.node"
        "dns.node"
        "vpn.node"
        "monitoring.node"
        "nas.node"
        "ups.node"
      ]
      ++ lib.optional (lib.any (isHost settings) (settings.tailscale.routers or [ ])) "tailscale.routers";
  };
  machine = {
    title = "The machine itself";
    works = false;
    what = "nixlab never partitions, erases, encrypts or boots a host (no disko, impermanence, boot loader), nor changes its users, SSH, firewall or Nix: they stay yours";
    fix = "a machine nixlab should own is a node (nixlab install)";
  };
}
