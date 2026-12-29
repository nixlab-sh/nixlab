# The lab-hosted repository (modules/core/git-server, gitServer.*): one
# toggle. With gitServer.enable (gitRepository kept as it was), a Forgejo
# of the lab's own (a core service, not apps.forgejo) runs on the first
# master, reached through the gateway (an external route) and, by the nodes
# and the cluster, at its plain HTTP port there (LAN only), the nodes
# upgrading from the branch only checked commits reach; every reader
# follows it (the nodes' upgrades, nightly and continuous, the GitOps
# render's target). That node, and only it, makes the repository by itself
# (copied from gitRepository), keeps nixlab's workflow in it, and runs the
# check on a runner with Nix: niced, idle I/O, a memory limit and a
# timeout; with per-app backups it's backed up into its own repository. It
# runs beside the catalog's Forgejo without sharing anything. Off,
# everything reads gitRepository again. The settings' checks refuse what
# can't work, each saying what to do. The VM test (tests/vm/git-server.nix)
# pushes for real.
{
  baseVars,
  expect,
  is,
  lib,
  mkTestLab,
  typedVars,
}:

let
  overrides = {
    gitServer.enable = true;
    autoUpgrade.mode = "continuous";
    nodes = {
      tmaster.address = "192.168.1.10";
      tworker.address = "192.168.1.11";
    };
    backups = {
      target = "s3://homelab-backup@us-east-1/apps";
      s3Endpoint = "http://192.168.1.1:9000";
      apps.enable = true;
    };
  };
  # The toggle alone: gitRepository stays as it was.
  lab = mkTestLab { inherit overrides; };
  m = lab.nixosConfigurations.tmaster.config;
  w = lab.nixosConfigurations.tworker.config;
  url = "http://192.168.1.10:3030/homelab/lab.git";
  inherit (m.modules.gitServer) parts;
  read = drv: builtins.readFile (lib.getExe drv);
  run = read parts.check.run;
  check = read parts.check.realCheck;
  setup = m.systemd.services.nixlab-git-repository.script;
  runner = m.systemd.services.${parts.runner};
  instance = m.services.forgejo-runner.instances.nixlab-git;
  # Both: the lab's own and the catalog's Forgejo, on the same node.
  both = mkTestLab {
    overrides = lib.recursiveUpdate overrides {
      apps.forgejo = {
        enable = true;
        runtime = "native";
        node = "tmaster";
      };
    };
  };
  b = both.nixosConfigurations.tmaster.config;
  errorsOf =
    changes:
    (typedVars (lib.recursiveUpdate (removeAttrs baseVars [ "gitRepository" ]) changes))
    ._nixlab.derived.errors;
  saysIn = text: lib.any (lib.hasInfix text);
in
{
  git-server = expect "git-server" [
    (is (
      lab.vars._nixlab.derived.gitRepository == url && lab.vars.gitRepository == baseVars.gitRepository
    ) "the nodes and the cluster read Forgejo on the first master; gitRepository stays what it was")
    (is
      (
        m.systemd.services.nixlab-git.enable
        && lib.hasInfix "nixlab-git-forgejo web" m.systemd.services.nixlab-git.serviceConfig.ExecStart
        && m.systemd.services.nixlab-git.serviceConfig.User == "nixlab-git"
        && !m.services.forgejo.enable
        && !(w.systemd.services ? nixlab-git)
        && lib.elem "/var/lib/nixlab-git" (
          map (d: d.directory or d) m.environment.persistence."/persist".directories
        )
      )
      "the toggle runs a Forgejo of its own on that node (its own unit, user and state, kept across reboots), not the catalog's"
    )
    (is (
      let
        r = lab.vars.routes.nixlab-git;
      in
      r.host == "git.${baseVars.domain}"
      && r.address == "192.168.1.10"
      && r.port == 3030
      && r.exposure == "lan"
    ) "you reach it through the gateway, at git.<domain> (lan), like an app")
    (is (
      let
        remote = lib.head m.services.comin.remotes;
      in
      remote.url == url
      && remote.branches.main.name == "checked"
      && (lib.head w.services.comin.remotes).url == url
    ) "continuous deploys (comin) follow the checked branch of it, on every node")
    (is (
      w.modules.autoUpgrade.gate.args.repo == "git+${url}"
      && w.modules.autoUpgrade.gate.args.branch == "checked"
    ) "the nightly upgrade builds the checked branch of it")
    (is (
      lab.nixidyEnv.config.nixidy.target.repository == url
    ) "Argo CD or Flux syncs the rendered branch from it")
    (is
      (
        lib.hasInfix "upstream=${lib.escapeShellArg baseVars.gitRepository}" setup
        && lib.hasInfix "repos/migrate" setup
        && lib.hasInfix "mirror: false, private: false" setup
        && lib.hasInfix ''new_branch_name: "checked", old_branch_name: "main"'' setup
        && m.systemd.services.nixlab-git-repository.serviceConfig.Restart == "on-failure"
      )
      "at that deploy the node copies gitRepository into Forgejo itself (main already checked), retrying until it can"
    )
    (is (
      lib.hasInfix parts.workflow.file setup
      && lib.hasInfix "actions/secrets/NIXLAB_REPOSITORY" setup
      && lib.hasInfix "admin/actions/runners" setup
      && lib.hasInfix "runs-on: nixlab-git" parts.workflow.text
      && lib.hasInfix "nixlab-lab-check" parts.workflow.text
    ) "it keeps nixlab's workflow and its secret in the repository, and registers the runner")
    (is
      (
        instance.enable
        && instance.settings.runner.labels == [ "nixlab-git:host" ]
        && instance.settings.runner.capacity == 1
        && lib.elem parts.check.run instance.hostPackages
        && runner.serviceConfig.Nice == 19
        && runner.serviceConfig.IOSchedulingClass == "idle"
        && runner.serviceConfig.MemoryMax == "3G"
        && lib.elem "nixlab-git-runner" m.nix.settings.allowed-users
        && runner.serviceConfig.User == "nixlab-git-runner"
      )
      "the runner: on the node, with its Nix, one job at a time, niced, idle I/O, under check.memoryMax"
    )
    (is (
      let
        persisted = map (d: d.directory or d) m.environment.persistence."/persist".directories;
      in
      lib.all (f: dirOf f == "/var/lib/nixlab-git") parts.registration
      && lib.elem "/var/lib/nixlab-git" persisted
      && lib.elem "UUID:${lib.head parts.registration}" runner.serviceConfig.LoadCredential
      && instance.secrets.server.connections.default.token_url == lib.last parts.registration
    ) "the runner's registration is kept across reboots (never registered again, no stale runner)")
    (is
      (
        lib.hasInfix "timeout --kill-after=60 45m " run
        && lib.hasInfix "moved on" run
        && lib.hasInfix "turns gitServer off" run
        && lib.hasInfix "refs/heads/k8s-rendered" run
        && lib.hasInfix "refs/heads/checked" run
        && lib.hasInfix "[skip ci]" run
      )
      "the check's run: within check.timeoutMinutes; only on success the Secrets, the render and the checked branch move"
    )
    (is (
      lib.hasInfix ".githooks/pre-commit --all" check
      && lib.hasInfix "sync --generated-only" check
      && lib.hasInfix "checks.$system.$node" check
      && lib.hasInfix "#nixidyEnvs.$system.homelab.environmentPackage" check
    ) "the check: the leak guard, the generated Secrets, every node's configuration, the render (CI's)")
    (is (
      lib.hasInfix "ip saddr ${lab.vars.lan.subnet} tcp dport 3030 accept" m.networking.firewall.extraInputRules
      && !(w.systemd.services ? nixlab-git-repository)
      && !(w.services.forgejo-runner.instances ? nixlab-git)
    ) "the read side for the LAN only, and only on its node")
    (is (
      lib.any (end: lib.hasInfix "/nixlab-git${end}\n" m.systemd.services.nixlab-backup-git.script) [
        ""
        "'"
      ]
      && lib.hasInfix "systemctl stop nixlab-git.service" m.systemd.services.nixlab-backup-git.script
      && m.systemd.timers ? nixlab-backup-git
      && !(w.systemd.services ? nixlab-backup-git)
    ) "with per-app backups: its own restic repository, Forgejo stopped meanwhile")
    (is (
      both.vars._nixlab.derived.errors == [ ]
      && b.services.forgejo.enable
      && b.systemd.services.nixlab-git.enable
      && b.services.forgejo.stateDir != "/var/lib/nixlab-git"
      && b.services.forgejo.user != "nixlab-git"
      && b.services.forgejo.settings.server.HTTP_PORT != 3030
      && b.systemd.services ? nixlab-backup-forgejo
      && b.systemd.services ? nixlab-backup-git
      && (both.vars.routes.nixlab-git.host != "forgejo.${baseVars.domain}")
    ) "beside the catalog's Forgejo on the same node: its own unit, user, state, port, host and backup")
    (is (saysIn "must differ from apps.forgejo's" (
      errorsOf (
        lib.recursiveUpdate overrides {
          apps.forgejo.enable = true;
          gitServer.port = 3000;
        }
      )
    )) "its port the same as the catalog Forgejo's: refused")
    (is (
      let
        off = mkTestLab { overrides = lib.recursiveUpdate overrides { gitServer.enable = false; }; };
        o = off.nixosConfigurations.tmaster.config;
      in
      off.vars._nixlab.derived.gitRepository == baseVars.gitRepository
      && (lib.head o.services.comin.remotes).url == baseVars.gitRepository
      && (lib.head o.services.comin.remotes).branches.main.name == "main"
      && off.nixidyEnv.config.nixidy.target.repository == baseVars.gitRepository
      && !(o.systemd.services ? nixlab-git-repository)
    ) "off again: everything reads gitRepository's main again")
    (is (saysIn "set it to this repository's URL" (
      errorsOf (removeAttrs overrides [ "gitServer" ])
    )) "no gitRepository and no gitServer: refused, saying both ways")
    (is (saysIn "needs its fixed address" (
      errorsOf (removeAttrs overrides [ "nodes" ])
    )) "a node without a fixed address can't host it")
    (is (saysIn "gitServer.node: no node" (
      errorsOf (lib.recursiveUpdate overrides { gitServer.node = "nope"; })
    )) "a node that doesn't exist: refused")
    (is (errorsOf overrides == [ ]) "on, without any gitRepository (a lab that never had one): fine")
  ];
}
