# The lab-hosted repository (modules/core/git-server, gitServer.*): one
# toggle. With gitServer.enable (gitRepository kept as it was), what the
# nodes and the cluster read is the repository's read-only address on its
# node, mirrored from gitRepository at that deploy, and every reader follows it (the nodes' upgrades, nightly and
# continuous, and the GitOps render's target); that node, and only it, has
# the push user (your key, git-shell only), the bare repository kept across
# reboots and backed up, its hooks (the check before a push to main is
# taken, the render after) and the read side, open to the LAN only. The
# settings' checks refuse what can't work, each saying what to do. The VM
# test (tests/vm/git-server.nix) pushes for real.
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
  url = "http://192.168.1.10:9418/lab.git";
  inherit (m.modules.gitServer) hooks;
  read = drv: builtins.readFile (lib.getExe drv);
  pre = read hooks.preReceive;
  post = read hooks.postReceive;
  check = read hooks.realCheck;
  dirs = c: map (d: d.directory or d) c.environment.persistence."/persist".directories;
  errorsOf =
    changes:
    (typedVars (lib.recursiveUpdate (removeAttrs baseVars [ "gitRepository" ]) changes))
    ._nixlab.derived.errors;
  saysIn = text: lib.any (lib.hasInfix text);
in
{
  git-server = expect "git-server" [
    (is
      (lab.vars._nixlab.derived.gitRepository == url && lab.vars.gitRepository == baseVars.gitRepository)
      "the nodes and the cluster read the read-only address on the first master; gitRepository stays what it was"
    )
    (is (
      let
        script = m.systemd.services.nixlab-git-repository.script;
      in
      lib.hasInfix "upstream=${lib.escapeShellArg baseVars.gitRepository}" script
      && lib.hasInfix "fetch -q \"$upstream\" '+refs/heads/*:refs/heads/*' '+refs/tags/*:refs/tags/*'" script
      && m.systemd.services.nixlab-git-repository.serviceConfig.Restart == "on-failure"
    ) "at that deploy the node mirrors gitRepository's branches and tags itself, retrying until it can")
    (is (
      (lib.head m.services.comin.remotes).url == url && (lib.head w.services.comin.remotes).url == url
    ) "continuous deploys (comin) follow main of the lab-hosted repository, on every node")
    (is (
      w.modules.autoUpgrade.gate.args.repo == "git+${url}"
    ) "the nightly upgrade builds main of the lab-hosted repository")
    (is (
      lab.nixidyEnv.config.nixidy.target.repository == url
    ) "Argo CD or Flux syncs the rendered branch from the lab-hosted repository")
    (is (
      let
        key = lib.head m.users.users.git.openssh.authorizedKeys.keys;
      in
      lib.hasInfix "git-shell -c" key
      && lib.hasInfix "restrict" key
      && lib.hasSuffix baseVars.clusterSshKey key
    ) "the push user: your SSH key, git's own commands only, no forwarding")
    (is (lib.elem "git" m.nix.settings.allowed-users) "the check may use the node's Nix")
    (is (!(w.users.users ? git) && !(w.systemd.services ? nixlab-git-http)) "only its node hosts it")
    (is (lib.elem "/var/lib/nixlab-git" (dirs m)) "the repository is kept across reboots")
    (is (
      lib.hasInfix "git init -q --bare -b main" m.systemd.services.nixlab-git-repository.script
      && lib.hasInfix "core.hooksPath ${builtins.unsafeDiscardStringContext hooks.dir}" m.systemd.services.nixlab-git-repository.script
      && lib.hasInfix "receive.denyDeletes true" m.systemd.services.nixlab-git-repository.script
    ) "a bare repository, main its default branch, nixlab's hooks")
    (is (
      lib.hasInfix "git-http.py /var/lib/nixlab-git 9418" m.systemd.services.nixlab-git-http.serviceConfig.ExecStart
      && lib.hasInfix "ip saddr ${lab.vars.lan.subnet} tcp dport 9418 accept" m.networking.firewall.extraInputRules
      && !(lib.elem 9418 m.networking.firewall.allowedTCPPorts)
    ) "the read side: git's smart HTTP on gitServer.port, for lan.subnet only")
    (is
      (
        lib.hasInfix "timeout --kill-after=60 45m nice -n 19 ionice -c 3 " pre
        && lib.hasInfix "refs/heads/k8s-rendered" pre
        && lib.hasInfix "can't be deleted" pre
        && lib.hasInfix "nothing was taken" pre
        && lib.hasInfix "turns gitServer off" pre
      )
      "pre-receive: a push to main is checked first, niced, within check.timeoutMinutes; the rendered branch is never pushed"
    )
    (is (
      lib.hasInfix ".githooks/pre-commit --all" check
      && lib.hasInfix "sync --generated-only" check
      && lib.hasInfix "checks.$system.$node" check
      && lib.hasInfix "#nixidyEnvs.$system.homelab.environmentPackage" check
    ) "the check: the leak guard, the generated Secrets, every node's configuration, the render (CI's)")
    (is (
      lib.hasInfix "git update-ref \"$rendered\"" post
      && lib.hasInfix "chore(secrets): generate" post
      && lib.hasInfix "flock 9" post
      && lib.hasInfix "flock 9" pre
    ) "post-receive: the generated Secrets and the render published, one push at a time")
    (is (
      lib.hasInfix "/nixlab-git-lab" m.systemd.services.nixlab-backup-git.script
      && m.systemd.timers ? nixlab-backup-git
      && !(w.systemd.services ? nixlab-backup-git)
    ) "with per-app backups: restic of the repository, on their schedule")
    (is (
      let
        off = mkTestLab { overrides = lib.recursiveUpdate overrides { gitServer.enable = false; }; };
        o = off.nixosConfigurations.tmaster.config;
      in
      off.vars._nixlab.derived.gitRepository == baseVars.gitRepository
      && (lib.head o.services.comin.remotes).url == baseVars.gitRepository
      && off.nixidyEnv.config.nixidy.target.repository == baseVars.gitRepository
      && !(o.users.users ? git)
    ) "off again: everything reads gitRepository again, and nothing is hosted")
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
