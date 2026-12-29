# lib/helpers/order.nix: the explicit merge-order bands for
# networking.firewall.extraInputRules and a systemd service's preStart
# (modules/nixos/{base,cluster,extras,native}), and for
# systemd.tmpfiles.rules (tmpfiles.<layer>) and environment.systemPackages
# (packages.<writer>).
{
  expect,
  is,
  labs,
  lib,
}:

let
  order = import ../../lib/helpers/order.nix;
  # The documented layer order (extras/node.nix's import graph, outermost
  # to innermost): the comment in lib/helpers/order.nix lists them in this
  # order, and every writer's band (plus its small per-file offset) must
  # stay strictly increasing in it, or two files could silently swap
  # places in a rendered ruleset or preStart script.
  layers = [
    "extras"
    "cluster"
    "native"
    "base"
  ];
  values = map (name: order.${name}) layers;
  increasing = vs: lib.all (x: x) (lib.zipListsWith (a: b: a < b) vs (lib.drop 1 vs));

  # systemd.tmpfiles.rules' bands, in the order lib/helpers/order.nix
  # documents them (the file's own order today, deepest writer first).
  tmpfilesLayers = [
    "apps"
    "cluster"
    "base"
    "services"
    "native"
  ];
  tmpfilesValues = map (name: order.tmpfiles.${name}) tmpfilesLayers;
  # Where a rule is in a node's merged list (null: not there).
  rulesOf = lab: lab.nixosConfigurations.tmaster.config.systemd.tmpfiles.rules;
  indexOf = rules: rule: lib.lists.findFirstIndex (r: r == rule) null rules;
  before =
    rules: a: b:
    let
      i = indexOf rules a;
      j = indexOf rules b;
    in
    i != null && j != null && i < j;
  # Each band's own rule on a node: impermanence's (base), k3s' (cluster),
  # monitoring's natively (services).
  private = "z /var/lib/private 0700 root root -";
  k3sBin = "L+ /usr/local/bin - - - - /run/current-system/sw/bin/";
  metrics = "d /var/lib/nixlab-metrics 0755 root root -";

  # environment.systemPackages' bands, in the order lib/helpers/order.nix
  # documents them (the system path's own order today).
  packagesWriters = [
    "storage"
    "leftovers"
    "backups"
    "bootstrap"
    "cluster"
    "base"
  ];
  packagesValues = map (name: order.packages.${name}) packagesWriters;
  # Where a package is in the master's merged list, by name.
  packagesOf = lab: map lib.getName lab.nixosConfigurations.tmaster.config.environment.systemPackages;
in
{
  lib-order = expect "lib-order" [
    (is (lib.all (n: builtins.isInt order.${n}) layers) "every documented layer has an integer band")
    (is
      (
        let
          pairs = lib.zipListsWith (a: b: a < b) values (lib.drop 1 values);
        in
        lib.all (x: x) pairs
      )
      "the bands are strictly increasing in the documented layer order (extras < cluster < native < base)"
    )
    (is (lib.all builtins.isInt tmpfilesValues) "every documented tmpfiles layer has an integer band")
    (is (increasing tmpfilesValues) "the tmpfiles bands are strictly increasing in the documented layer order (apps < cluster < base < services < native)")
    (is (lib.all (v: v > 500 && v < 1000) tmpfilesValues)
      "the tmpfiles bands sit between mkBefore (500) and the default priority (1000): nixlab's rules ahead of NixOS's own and any unbanded one"
    )
    (is (before (rulesOf labs.default) k3sBin
      private
    ) "on Kubernetes, k3s' rules (cluster) come before impermanence's /var/lib/private (base)")
    (is (before (rulesOf labs.no-kubernetes-multi) private metrics)
      "natively, impermanence's /var/lib/private (base) comes before monitoring's textfile directory (services)"
    )
    (is (lib.all builtins.isInt packagesValues) "every documented systemPackages writer has an integer band")
    (is (increasing packagesValues) "the systemPackages bands are strictly increasing in the documented order (storage < leftovers < backups < bootstrap < cluster < base)")
    (is (lib.all (v: v > 500 && v < 1000)
      packagesValues
    ) "the systemPackages bands sit between mkBefore (500) and the default priority (1000)")
    (is
      (
        let
          names = packagesOf labs.default;
        in
        before names "kubectl" "k3s" && before names "k3s" "vim"
      )
      "on the master, the bootstrap's kubectl comes before k3s (cluster), and k3s before the base tools' vim (base)"
    )
  ];
}
