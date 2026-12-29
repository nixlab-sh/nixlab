# The lab's size following vars.nix (modules/size/plan.nix, as mkNixlab
# evaluates it): a cluster whose vars.nix says Kubernetes off and one node
# runs the intermediate step instead (k3s on, every app natively, its data
# handed back; the size controller on the first master, k3s off for good
# once it says so), and what holds it is data: per-app backups off, an app
# set to run on Kubernetes. Then the lab stays as it was, nothing moved.
# nixlab shrink's plan is the same evaluation (size.preview.shrink).
{
  lib,
  expect,
  is,
  mkTestLab,
  soloMaster,
}:

let
  backups = {
    target = "s3://homelab-backup@auto/apps";
    s3Endpoint = "https://s3.example";
    apps.enable = true;
  };
  # (One machine without Kubernetes: the internal CA, no Pi-hole, as
  # tests/labs/native.nix's.)
  common = {
    apps.whoami.enable = true;
    cloudflare.enable = false;
    dns.enable = false;
    inherit backups;
  };
  # A cluster (the test lab: tmaster and tworker) with the catalog's whoami
  # on Kubernetes, and per-app backups.
  cluster =
    extra:
    mkTestLab {
      extraCatalog = ../catalog;
      overrides = lib.recursiveUpdate (common // { nodes.tmaster.address = "192.168.1.10"; }) extra;
    };
  # The same, as vars.nix shrinks it: Kubernetes off, tmaster alone.
  shrunk =
    extra:
    mkTestLab {
      extraCatalog = ../catalog;
      overrides = lib.recursiveUpdate (common // { kubernetes.enable = false; }) extra;
      replace.nodes.tmaster = soloMaster "192.168.1.10";
    };
  master = lab: lab.nixosConfigurations.tmaster.config;
  hasHold = lab: words: lib.any (h: lib.all (w: lib.hasInfix w h) words) lab.size.holds;
in
{
  size-shrinking =
    let
      lab = shrunk { };
      m = master lab;
    in
    expect "size-shrinking" [
      (is (
        lab.size.phase == "shrinking"
      ) "Kubernetes off and one node left, profile still \"cluster\": it shrinks")
      (is (lab.size.holds == [ ]) "nothing holds it: per-app backups carry whoami's data")
      (is (
        lab.vars.kubernetes.enable && !lab.vars.kubernetes.runsApps
      ) "on its way, k3s stays on, and the apps run natively (kubernetes.runsApps = false)")
      (is (lab.catalogApps.placement.whoami.runtime == "native") "whoami runs natively on tmaster")
      (is (lab.size.movers == [ "whoami" ]) "whoami's data is handed back")
      (is m.services.k3s.enable "tmaster still runs k3s")
      (is (
        m.systemd.services.k3s.unitConfig.ConditionPathExists == "!/var/lib/nixlab/size/kubernetes-off"
      ) "once the controller turned Kubernetes off, k3s stays off")
      (is (
        m.systemd.services ? nixlab-size && m.systemd.timers ? nixlab-size
      ) "the size controller runs on the first master")
      (is (m.systemd.services ? nixlab-size-leave) "and each node with k3s has its way out")
    ];

  size-held-without-backups =
    let
      lab = shrunk { backups.apps.enable = false; };
    in
    expect "size-held-without-backups" [
      (is (lab.size.phase == "held") "whoami's data couldn't come back: it holds")
      (is (hasHold lab [
        "whoami"
        "backups.apps.enable"
      ]) "saying which app, and what to turn on")
      (is (
        lab.vars.kubernetes.enable && lab.vars.kubernetes.runsApps
      ) "nothing moves: k3s on, the apps where they were")
      (is (lab.catalogApps.placement.whoami.runtime == "kubernetes") "whoami stays on Kubernetes")
      (is (lab.size.finalFor "tmaster" == null) "and there's no system to switch to")
    ];

  size-held-pinned =
    let
      lab = shrunk { apps.whoami.runtime = "kubernetes"; };
    in
    expect "size-held-pinned" [
      (is (lab.size.phase == "held") "an app set to run on Kubernetes holds it")
      (is (hasHold lab [
        "set to run on Kubernetes"
        "whoami"
      ]) "saying which")
    ];

  # The other labs: as written.
  size-steady =
    let
      one = mkTestLab {
        extraCatalog = ../catalog;
        overrides = common // {
          profile = "single";
          kubernetes.enable = false;
        };
        replace.nodes.tmaster = soloMaster "192.168.1.10";
      };
      lab = cluster { };
    in
    expect "size-steady" [
      (is (
        one.size.phase == "steady" && !one.vars.kubernetes.enable
      ) "one machine without Kubernetes is just that")
      (is (!((master one).systemd.services ? nixlab-size)) "with no controller")
      (is (lab.size.phase == "steady" && lab.vars.kubernetes.runsApps) "a cluster is just that")
      (is (
        lab.size.nodes == [
          "tmaster"
          "tworker"
        ]
      ) "the controller keeps the machines in vars.nix in the cluster")
      (is ((master lab).systemd.services ? nixlab-size) "its controller says which haven't joined")
      (is (
        lab.size.preview.shrink.phase == "shrinking" && lab.size.preview.shrink.keep == "tmaster"
      ) "nixlab shrink's plan: the same evaluation, onto tmaster")
      (is (
        (cluster { backups.apps.enable = false; }).size.preview.shrink.phase == "held"
      ) "and what would hold it")
    ];
}
