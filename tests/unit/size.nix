# The lab's size following vars.nix (modules/size/plan.nix, as mkNixlab
# evaluates it): a cluster's vars.nix written as one machine without
# Kubernetes (profile = "single", one node) is built as written, carrying
# its transition (nixlab-size-transition): the same lab as a
# cluster, k3s on, every app natively, its data handed back, the size
# controller turning k3s off for good once it says so; CI renders the
# transition. What holds it is data: per-app backups off, an app set to
# run on Kubernetes; then the machine runs the transition with the apps
# where they are. nixlab shrink's plan is the
# same evaluation (size.preview.shrink).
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
  # The same, as vars.nix shrinks it in one push: one machine, tmaster,
  # without Kubernetes, and the line saying it was a cluster.
  shrunk =
    extra:
    mkTestLab {
      extraCatalog = ../catalog;
      overrides = lib.recursiveUpdate (
        common
        // {
          profile = "single";
          kubernetes = {
            enable = false;
            retire = true;
          };
        }
      ) extra;
      replace.nodes.tmaster = soloMaster "192.168.1.10";
    };
  master = lab: lab.nixosConfigurations.tmaster.config;
  hasHold = lab: words: lib.any (h: lib.all (w: lib.hasInfix w h) words) lab.size.holds;
in
{
  size-shrinking =
    let
      lab = shrunk { };
      t = lab.size.transitionLab;
      m = master lab;
      tm = master t;
    in
    expect "size-shrinking" [
      (is (
        lab.size.phase == "final" && lab.size.transition == "shrinking"
      ) "one machine without Kubernetes, once a cluster: built as written, with its transition")
      (is (lab.size.holds == [ ]) "nothing holds it: per-app backups carry whoami's data")
      (is (
        !lab.vars.kubernetes.enable && lab.catalogApps.placement.whoami.runtime == "native"
      ) "as written: no Kubernetes, whoami natively")
      (is (!m.services.k3s.enable) "no k3s in the system it boots")
      (is (lib.hasInfix "nixlab-size-transition" m.system.systemBuilderCommands) "which carries its transition")
      (is (
        m.systemd.services ? nixlab-size-select && m.systemd.services ? nixlab-size
      ) "and picks it from the machine's live state, its controller saying where it is")
      (is (!(m.system.preSwitchChecks ? nixlab-size)) "Kubernetes off in one push isn't refused")
      (is (
        t.vars.profile == "cluster" && t.vars.kubernetes.enable && !t.vars.kubernetes.runsApps
      ) "the transition: a cluster, k3s on, the apps natively (kubernetes.runsApps = false)")
      (is (
        lab.nixidyEnvs.homelab.config.nixlab.nativeApps ? whoami
      ) "CI renders the transition: the cluster GitOps still syncs, whoami handed back from there")
      (is (t.catalogApps.placement.whoami.runtime == "native") "whoami runs natively on tmaster there")
      (is (lab.size.movers == [ "whoami" ]) "whoami's data is handed back")
      (is tm.services.k3s.enable "tmaster still runs k3s in the transition")
      (is (
        tm.systemd.services.k3s.unitConfig.ConditionPathExists == "!/var/lib/nixlab/size/kubernetes-off"
      ) "once the controller turned Kubernetes off, k3s stays off")
      (is (
        tm.systemd.services ? nixlab-size && tm.systemd.timers ? nixlab-size
      ) "the size controller runs on the first master")
      (is (tm.systemd.services ? nixlab-size-leave) "and each node with k3s has its way out")
      (is (
        let
          script = builtins.readFile tm.systemd.services.nixlab-size.serviceConfig.ExecStart;
          hold = lib.head (lib.splitString "touch \"$off\"" script);
        in
        lib.hasInfix "hold Kubernetes stays on on $host while these are in the cluster but were never in vars.nix" hold
      ) "it turns Kubernetes off only once no machine it never listed is left in the cluster")
    ];

  size-held-without-backups =
    let
      lab = shrunk { backups.apps.enable = false; };
      t = lab.size.transitionLab;
    in
    expect "size-held-without-backups" [
      (is (lab.size.transition == "held") "whoami's data couldn't come back: it holds")
      (is (hasHold lab [
        "whoami"
        "backups.apps.enable"
      ]) "saying which app, and what to turn on")
      (is (
        t.vars.kubernetes.enable && t.vars.kubernetes.runsApps
      ) "nothing moves: k3s on, the apps where they were")
      (is (t.catalogApps.placement.whoami.runtime == "kubernetes") "whoami stays on Kubernetes")
      (is (master lab).services.k3s.enable "the machine runs the transition itself: k3s stays")
    ];

  size-held-pinned =
    let
      lab = shrunk { apps.whoami.runtime = "kubernetes"; };
    in
    expect "size-held-pinned" [
      (is (lab.size.transition == "held") "an app set to run on Kubernetes holds it")
      (is (hasHold lab [
        "set to run on Kubernetes"
        "whoami"
      ]) "saying which")
    ];

  # One machine without Kubernetes and without kubernetes.retire: a lab that
  # never was a cluster, or finished shrinking (the line removed), carries
  # nothing of one: no transition, no cluster render.
  size-no-transition =
    let
      fresh = mkTestLab {
        extraCatalog = ../catalog;
        overrides = common // {
          profile = "single";
          kubernetes.enable = false;
        };
        replace.nodes.tmaster = soloMaster "192.168.1.10";
      };
      finished = shrunk { kubernetes.retire = false; };
      none =
        name: lab:
        let
          m = master lab;
        in
        [
          (is (lab.size.phase == "steady" && lab.size.transitionLab == null) "${name}: no transition")
          (is (
            !(lib.hasInfix "size-transition" m.system.systemBuilderCommands)
            && !(m.systemd.services ? nixlab-size-select)
            && !(m.systemd.services ? nixlab-size)
          ) "${name}: its system carries none, and runs no size controller")
          (is (
            lab.nixidyEnvs.homelab.environmentPackage.drvPath == lab.nixidyEnv.environmentPackage.drvPath
          ) "${name}: CI renders the lab as written, not a cluster")
        ];
    in
    expect "size-no-transition" (
      none "a fresh one-machine lab" fresh ++ none "a finished shrink" finished
    );

  # kubernetes.retire where it means nothing is a mistake.
  size-retire-refused = expect "size-retire-refused" [
    (is (lib.any (e: lib.hasInfix "kubernetes.retire = true is for shrinking" e)
      (cluster { kubernetes.retire = true; }).errors
    ) "on a cluster with Kubernetes on")
  ];

  # A cluster as written.
  size-steady =
    let
      lab = cluster { };
    in
    expect "size-steady" [
      (is (
        lab.size.phase == "steady" && lab.size.transition == null && lab.vars.kubernetes.runsApps
      ) "a cluster is just that")
      (is (
        lab.size.nodes == [
          "tmaster"
          "tworker"
        ]
      ) "the controller keeps the machines in vars.nix in the cluster")
      (is ((master lab).systemd.services ? nixlab-size) "its controller says which haven't joined")
      (is (
        lab.size.preview.shrink.transition == "shrinking" && lab.size.preview.shrink.keep == "tmaster"
      ) "nixlab shrink's plan: the same evaluation, onto tmaster")
      (is (
        (cluster { backups.apps.enable = false; }).size.preview.shrink.transition == "held"
      ) "and what would hold it")
    ];
}
