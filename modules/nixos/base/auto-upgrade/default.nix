{
  config,
  lib,
  pkgs,
  ...
}:

# The nodes upgrade themselves from main of your repository (gitRepository;
# see vars.nix "UPDATES"):
# - nightly (the default): every node builds main and switches to it, one
#   node at a time with the master first. It reboots only when the kernel or
#   initrd changed, and only inside the reboot window. With Kubernetes, each
#   node also waits for the nodes before it to have upgraded and be Ready,
#   follows the commit they upgraded to, stops when one of them failed, and
#   drains itself before a reboot (gate.nix). And a node whose pod waits for
#   a catalog app's NixOS image (built at its switch) switches to main by
#   itself within minutes, without a reboot (imageSwitch; gate.nix
#   imageUpgrade).
# - continuous: comin on every node pulls main every pollSeconds and deploys
#   each new commit; a commit that fails to build or switch leaves the node on
#   its last good system, staggered (masters first, staggerSeconds apart).
#   No reboots: a new kernel waits for the next one.
let
  # What this module reads of the lab: the top-level evaluation's
  # configuration (nixlab.top, modules/top-level.nix), not module
  # arguments threaded in through specialArgs.
  topLab = config.nixlab.top.lab;
  userVars = topLab.settings;
  hostname = config.networking.hostName;
  nixlab = topLab.library;
  vars = userVars;
  # Typed, with their defaults (modules/vars/options.nix).
  cfg = vars.autoUpgrade;

  nodesLib = nixlab.nodes;
  # Master first, then the workers by name; each starts spacingMinutes later.
  order = nodesLib.upgradeOrder vars;
  position = lib.lists.findFirstIndex (n: n.hostname == hostname) 0 order;

  pad = n: lib.fixedWidthString 2 "0" (toString n);
  startMinute = nodesLib.upgradeStart vars position;
  start = "${pad (startMinute / 60)}:${pad (lib.mod startMinute 60)}";

  # The flake names each node's configuration after its key in nodes, which
  # can differ from its hostname.
  configName = lib.findFirst (n: vars.nodes.${n}.hostname == hostname) hostname (
    lib.attrNames vars.nodes
  );

  # The repository Argo CD uses (gitRepository, or the lab-hosted copy:
  # modules/core/git-server); Nix fetches it as a git flake.
  repository = vars._nixlab.derived.gitRepository;
  # main, or with gitServer.enable the branch only checked commits reach.
  branch = vars._nixlab.derived.upgradeBranch;
  # From the lab's own git server (gitServer.enable), over plain HTTP:
  # only a commit signed with the cluster key is built
  # (modules/core/git-server/verified.nix). comin checks it itself; the
  # nightly upgrade builds from a local copy its tip is verified into first.
  verifiedLib = nixlab.core.gitServer.verified;
  verified = verifiedLib.enabled vars;
  signers = pkgs.writeText "nixlab-allowed-signers" (verifiedLib.allowedSigners vars);
  mirror = "/var/lib/nixlab-upgrade/verified.git";
  verifiedFetch = verifiedLib.fetch {
    inherit
      pkgs
      branch
      signers
      mirror
      ;
    url = repository;
  };
  flakeRepo = if verified then "git+file://${mirror}" else "git+${repository}";
  flake = "${flakeRepo}?ref=${branch}#${configName}";

  nightly = cfg.enable && cfg.mode == "nightly";
  continuous = cfg.enable && cfg.mode == "continuous";
  metrics = vars.monitoring.enable;
  kube = vars.kubernetes.enable;
  # Without Kubernetes there's nothing cluster-wide to wait on or drain to:
  # those nodes keep upgrading by the clock alone (docs/updates.md).
  gated = nightly && kube;
  # Switch by itself for a missing catalog image: with continuous deploys the
  # node already switches to each commit.
  imageSwitch = gated && cfg.imageSwitch;
  isMaster = (lib.findFirst (n: n.hostname == hostname) { } order).master or false;

  # Each upgrade's result, for monitoring's NixlabUpgradeFailed alert
  # (node-exporter reads the directory). $1: 1 (worked) or 0.
  writeMetrics = ''
    d=/var/lib/nixlab-metrics; mkdir -p $d
    # mode: continuous deploys run only when there's a new commit, so their
    # last run says nothing about whether upgrades still work.
    printf 'nixlab_upgrade_success{mode="%s"} %s\nnixlab_upgrade_last_run_timestamp_seconds{mode="%s"} %s\n' \
      ${cfg.mode} "$1" ${cfg.mode} "$(${pkgs.coreutils}/bin/date +%s)" > $d/upgrade.prom.tmp
    mv $d/upgrade.prom.tmp $d/upgrade.prom
  '';

  gateArgs = {
    inherit
      pkgs
      lib
      hostname
      configName
      metrics
      writeMetrics
      ;
    inherit (cfg) allowReboot rebootWindow;
    repo = flakeRepo;
    inherit branch;
    fetch = lib.optionalString verified (lib.getExe verifiedFetch);
    earlier = map (n: n.hostname) (lib.take position order);
    drain = lib.length order > 1;
    waitSeconds = cfg.waitMinutes * 60;
    drainSeconds = cfg.drainMinutes * 60;
    nix = config.nix.package;
    inherit (config.system.build) nixos-rebuild;
    shutdown = config.systemd.package;
    systemctl = config.systemd.package;
    pendingFile = "/var/lib/nixlab-upgrade/pending";
    # A master reads the nodes with its admin kubeconfig, a worker with k3s'
    # controller credentials (gate.nix).
    readKubeconfig =
      if isMaster then
        "/etc/rancher/k3s/k3s.yaml"
      else
        "/var/lib/rancher/k3s/agent/k3scontroller.kubeconfig";
    catalogRepository = nixlab.oci.repository "";
  }
  // config.modules.autoUpgrade.testOverrides;
  gate = import ./gate.nix gateArgs // {
    args = gateArgs;
  };
in
{
  options.modules.autoUpgrade.testOverrides = lib.mkOption {
    type = lib.types.attrsOf lib.types.anything;
    default = { };
    internal = true;
    description = "VM tests: arguments of gate.nix to replace (stand-in commands, paths).";
  };
  # (For the tests: the scripts, and what they were made from.)
  options.modules.autoUpgrade.gate = lib.mkOption {
    type = lib.types.raw;
    readOnly = true;
    internal = true;
    default = gate;
  };

  config.system.autoUpgrade = lib.mkIf nightly {
    enable = true;
    inherit flake;
    dates = start;
    # Fetch main again every night instead of using a cached copy.
    flags = [
      "--refresh"
      "--print-build-logs"
    ];
    randomizedDelaySec = "0";
    persistent = true; # a node that was off at its time catches up at boot
    inherit (cfg) allowReboot;
    inherit (cfg) rebootWindow;
  };

  config.services.comin = lib.mkIf continuous {
    enable = true;
    # Staggered, masters first: the first node deploys at once, each next
    # one staggerSeconds later (comin confirms the deploy after the delay).
    deployConfirmer =
      if position == 0 || cfg.staggerSeconds == 0 then
        { mode = "without"; }
      else
        {
          mode = "auto";
          autoconfirm_duration = position * cfg.staggerSeconds;
        };
    # comin builds nixosConfigurations.<hostname>.
    hostname = configName;
    sshAllowedSignersPath = lib.mkIf verified (toString signers);
    remotes = [
      {
        name = "origin";
        url = repository;
        branches.main.name = branch;
        poller.period = cfg.pollSeconds;
      }
    ];
    # The result of each deploy, and the commit it deployed (nix run .#status).
    postDeploymentCommand = pkgs.writeShellScript "nixlab-comin-deployed" ''
      [ "$COMIN_STATUS" = done ] || [ "$COMIN_STATUS" = failed ] || exit 0
      mkdir -p /var/lib/nixlab
      printf '%s %s\n' "$COMIN_GIT_SHA" "$COMIN_STATUS" > /var/lib/nixlab/deployed
      ${lib.optionalString metrics ''
        set -- "$([ "$COMIN_STATUS" = done ] && echo 1 || echo 0)"
        ${writeMetrics}
      ''}
    '';
    # A commit that fails to build never reaches the deploy step (nor
    # postDeploymentCommand): record the failure here (COMIN_STATUS is
    # "built", "already built" or "failed").
    postBuildCommand = lib.mkIf metrics (
      pkgs.writeShellScript "nixlab-comin-built" ''
        [ "$COMIN_STATUS" = failed ] || exit 0
        set -- 0
        ${writeMetrics}
      ''
    );
  };

  config.systemd.services = lib.mkMerge [
    {
      # Verified into the local copy first (nightly, from the lab's git server).
      nixos-upgrade.preStart = lib.mkIf (nightly && verified) "${lib.getExe verifiedFetch} >/dev/null";
      nixos-upgrade.serviceConfig.ExecStopPost = lib.mkIf (nightly && metrics && !gated) (
        pkgs.writeShellScript "nixlab-upgrade-metrics" ''
          set -- "$([ "$SERVICE_RESULT" = success ] && echo 1 || echo 0)"
          ${writeMetrics}
        ''
      );
    }
    (lib.mkIf gated {
      # The gate, the upgrade (pinned to the commit the gate chose) and the
      # drain before a reboot replace nixpkgs' script (gate.nix).
      nixos-upgrade = {
        script = lib.mkForce (lib.getExe gate.upgrade);
        serviceConfig.ExecStopPost = lib.getExe gate.report;
      };
      # After a reboot for an upgrade: uncordon once Ready. Only when a
      # drain is pending, and never holding up the boot: Type=simple is
      # started (not finished) for multi-user.target, which a oneshot
      # waiting for k3s would block.
      nixlab-upgrade-rejoin = {
        description = "Uncordon this node after its upgrade's reboot";
        wantedBy = [ "multi-user.target" ];
        after = [ "k3s.service" ];
        restartIfChanged = false;
        unitConfig.ConditionPathExists = gate.args.pendingFile;
        serviceConfig = {
          Type = "simple";
          ExecStart = lib.getExe gate.rejoin;
        };
      };
    })
    (lib.mkIf imageSwitch {
      # A pod on this node waits for a catalog image: switch to main now.
      nixlab-image-upgrade = {
        description = "Upgrade this node when a catalog image it needs is missing";
        after = [ "k3s.service" ];
        # It waits for the upgrade it starts: the switch mustn't stop it.
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe gate.imageUpgrade;
        };
      };
    })
  ];
  config.systemd.timers.nixlab-image-upgrade = lib.mkIf imageSwitch {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "5min";
      OnUnitInactiveSec = "3min";
    };
  };
  config.nixlab.persist.directories = lib.mkIf cfg.enable (
    lib.genAttrs (
      lib.optional metrics "/var/lib/nixlab-metrics"
      # A drain pending across the upgrade's reboot (gate.nix).
      ++ lib.optional gated "/var/lib/nixlab-upgrade"
      # comin's state: what it deployed, so a reboot doesn't redeploy.
      ++ lib.optional continuous "/var/lib/comin"
      # comin's last deploy; the commit imageSwitch last upgraded for.
      ++ lib.optional (continuous || imageSwitch) "/var/lib/nixlab"
    ) (_: { })
  );
}
