{
  config,
  lib,
  ...
}:

let
  # What this module reads of the lab: the top-level evaluation's
  # configuration (nixlab.top, modules/top-level.nix), not module
  # arguments threaded in through specialArgs.
  topLab = config.nixlab.top.lab;
  userVars = topLab.settings;
  nodeVars = topLab.library.nodes.byHostname topLab.settings config.networking.hostName;
  vars = userVars;
  node = nodeVars;
in
{
  imports = [
    ./configuration.nix
  ]
  # (DNS's, single sign-on's, the gateway's, the VPN's, monitoring's, the
  # backups', storage's and the native apps' NixOS modules aren't here at
  # all: they're on nixlab's top-level evaluation, whose NixOS modules
  # every node gets alongside this one - lib/build/mk-nixlab.nix
  # modulesFor, docs/architecture-direction.md step F.)
  ++ [
    ../extras/tunnel
  ];

  config = {
    # Every node finds the others by name without mDNS or router DNS, for the
    # nodes with a fixed address (nodes.<name>.address).
    networking.hosts = lib.listToAttrs (
      map (n: lib.nameValuePair n.address [ n.hostname ]) (
        lib.filter (n: n ? address) (lib.attrValues vars.nodes)
      )
    );

    modules = {
      # Without Kubernetes (kubernetes.enable = false), no k3s and no
      # cluster setup: apps run natively (native-apps, native-gateway).
      k3s = {
        inherit (vars.kubernetes) enable;
        inherit (node) master;
      };
      k8s.enable = node.master && vars.kubernetes.enable;
    };
  };
}
