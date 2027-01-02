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
#
# The lab's users (users.<name>) get an account each through their
# contract (lib/catalog/users.nix sync, Forgejo's steps run for real here
# against a stand-in API: made once, admins Forgejo's, one removed
# disabled, never deleted), their first passwords generated Secrets; with
# single sign-on, Forgejo's login through the lab's provider. Renovate runs
# on the node against it on a timer (its config here: a real run needs
# the internet, so the VM test doesn't), its branches checked by the same
# workflow.
{
  baseVars,
  expect,
  is,
  lib,
  pkgs,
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

  # The lab's people (alice, an admin, and bob: tests/labs/base.nix).
  usersUnit = m.systemd.services.nixlab-git-users;
  secretsOf = l: l.nixidyEnv.config.nixlab.appSecrets;
  renovateUnit = m.systemd.services.nixlab-git-renovate;
  # Renovate off.
  noRenovate = mkTestLab {
    overrides = lib.recursiveUpdate overrides { gitServer.renovate.enable = false; };
  };
  nr = noRenovate.nixosConfigurations.tmaster.config;
  # Single sign-on, natively (no Kubernetes: the provider on the node too).
  withSso = mkTestLab {
    overrides = lib.recursiveUpdate overrides {
      kubernetes.enable = false;
      sso.enable = true;
    };
  };
  s = withSso.nixosConfigurations.tmaster.config;

  # Forgejo's steps for the users, run for real through the contract's sync
  # (three deploys: alice and bob; bob removed; bob back), against a
  # stand-in API and CLI that log what they're asked.
  usersRun =
    let
      contract = (import ../nixlab-deps.nix { inherit lib; }).nixlab.catalog.users;
      people = names: lib.filterAttrs (n: _: lib.elem n names) parts.users.people;
      syncFor = names: ''
        ${contract.sync (people names) parts.users.userSteps}
      '';
    in
    pkgs.runCommand "test-git-server-users" { nativeBuildInputs = [ pkgs.jq ]; } ''
      set -euo pipefail
      export CREDENTIALS_DIRECTORY=$PWD/creds
      mkdir creds && echo alice-pw >creds/user-alice && echo bob-pw >creds/user-bob
      touch made log
      api=http://forgejo/api/v1
      nixlab_users_state=$PWD/state/.nixlab-users
      # GET <api>/users/<name>: whether it exists; -X <method> ... <url>: logged.
      call() {
        if [ "$1" = -X ]; then
          echo "$2 ''${*: -1} $(jq -c .)" >>log
        else
          grep -qx "''${1##*/}" made
        fi
      }
      nixlab-git-forgejo() {
        echo "create $*" >>log
        echo "$5" >>made
      }
      none() { ! grep -q "$1" log; }

      ${syncFor [
        "alice"
        "bob"
      ]}
      grep -q 'create admin user create --username alice --email alice@example.org --password alice-pw' log
      grep -q 'create admin user create --username bob' log
      grep -qF 'PATCH http://forgejo/api/v1/admin/users/alice {"login_name":"alice","source_id":0,"admin":true,"prohibit_login":false}' log
      grep -qF 'PATCH http://forgejo/api/v1/admin/users/bob {"login_name":"bob","source_id":0,"admin":false,"prohibit_login":false}' log
      none '"prohibit_login":true'

      : >log
      ${syncFor [ "alice" ]}
      none create
      grep -qF 'PATCH http://forgejo/api/v1/admin/users/bob {"login_name":"bob","source_id":0,"admin":false,"prohibit_login":true}' log
      none DELETE

      : >log
      ${syncFor [
        "alice"
        "bob"
      ]}
      none create
      grep -qF 'admin/users/bob {"login_name":"bob","source_id":0,"admin":false,"prohibit_login":false}' log
      touch $out
    '';
in
{
  # Removing a user disables their account in it, never deletes it.
  git-server-users = usersRun;

  git-server = expect "git-server" [
    (is
      (
        let
          sec = secretsOf lab;
        in
        sec.nixlab-git-user-alice.namespace == "nixlab-git"
        && sec.nixlab-git-user-alice.keys.password.generate == 24
        && sec.nixlab-git-user-alice.keys.password.name == "nixlab_git_user_alice_password"
        && sec ? nixlab-git-user-bob
        && sec.nixlab-git-renovate.keys.password.generate == 24
        && m.sops.secrets.nixlab-nixlab-git-user-alice-password.key == "stringData/password"
        && lib.hasSuffix "/nixlab-git/nixlab-git-user-alice.yaml" (
          toString m.sops.secrets.nixlab-nixlab-git-user-alice-password.sopsFile
        )
      )
      "each user's first password, and Renovate's account's, are generated Secrets (sops), read on its node"
    )
    (is
      (
        lib.hasInfix "name=${lib.escapeShellArg "alice"}" usersUnit.script
        && lib.hasInfix "admin=true" usersUnit.script
        && lib.hasInfix "name=${lib.escapeShellArg "bob"}" usersUnit.script
        && lib.hasInfix "admin=false" usersUnit.script
        && lib.hasInfix "/admin/users/$name" usersUnit.script
        && lib.elem "user-alice:/run/secrets/nixlab-nixlab-git-user-alice-password" usersUnit.serviceConfig.LoadCredential
        && usersUnit.serviceConfig.User == "nixlab-git"
        && lib.elem "nixlab-git-repository.service" usersUnit.after
        && parts.users.people.alice.admin
        && !parts.users.people.bob.admin
      )
      "every user gets an account in it (alice, an admin, a Forgejo admin; bob not), through the users' contract"
    )
    (is (
      let
        o = mkTestLab {
          inherit overrides;
          replace.users = { inherit (baseVars.users) alice; };
        };
        u = o.nixosConfigurations.tmaster.config.systemd.services.nixlab-git-users;
      in
      !(lib.hasInfix "name=${lib.escapeShellArg "bob"}" u.script)
      && lib.hasInfix "/.nixlab-users" u.script
      && !((secretsOf o) ? nixlab-git-user-bob)
    ) "bob removed: no account made for him, his kept listed to be disabled (git-server-users runs it)")
    (is (
      lib.hasInfix "user create --username \"$name\"" usersUnit.script
      && lib.hasInfix "collaborators/$name" usersUnit.script
      && lib.hasInfix "name=renovate" usersUnit.script
      && lib.elem "renovate:/run/secrets/nixlab-nixlab-git-renovate-password" usersUnit.serviceConfig.LoadCredential
    ) "Renovate's own account, with its generated password, may push to the repository")
    (is
      (
        renovateUnit.environment.RENOVATE_PLATFORM == "forgejo"
        && renovateUnit.environment.RENOVATE_ENDPOINT == "http://127.0.0.1:3031/api/v1/"
        && renovateUnit.environment.RENOVATE_REPOSITORIES == "homelab/lab"
        && renovateUnit.environment.RENOVATE_GIT_URL == "endpoint"
        && renovateUnit.environment.RENOVATE_REQUIRE_CONFIG == "required"
        && renovateUnit.environment.RENOVATE_PLATFORM_AUTOMERGE == "false"
        && renovateUnit.environment.RENOVATE_BRANCH_PREFIX == "renovate/"
        && !(renovateUnit.environment ? RENOVATE_TOKEN)
      )
      "Renovate: platform forgejo, against its own API, the lab's repository and its own renovate.json5"
    )
    (is
      (
        renovateUnit.serviceConfig.LoadCredential
        == "renovate:/run/secrets/nixlab-nixlab-git-renovate-password"
        && lib.hasInfix "RENOVATE_TOKEN=$token exec renovate" renovateUnit.script
        && lib.hasInfix "/users/$account/tokens" renovateUnit.script
        && lib.hasInfix "-K <(auth)" renovateUnit.script
      )
      "its token: made for each run from its generated password (a credential, never on a command line or in the repo)"
    )
    (is (
      m.systemd.timers.nixlab-git-renovate.timerConfig.OnCalendar == "*-*-* 03:00:00"
      && m.systemd.timers.nixlab-git-renovate.timerConfig.Persistent
      && renovateUnit.serviceConfig.Nice == 19
      && renovateUnit.serviceConfig.IOSchedulingClass == "idle"
      && renovateUnit.serviceConfig.MemoryMax == "2G"
      && renovateUnit.serviceConfig.TimeoutStartSec == "60min"
      && renovateUnit.serviceConfig.User == "nixlab-git-renovate"
      && lib.elem "nixlab-git-renovate" m.nix.settings.allowed-users
    ) "on its schedule, niced, idle I/O, under renovate.memoryMax and its timeout")
    (is (
      lib.hasInfix ''branches: [main, "renovate/**"]'' parts.workflow.text
      && lib.hasInfix "NIXLAB_BRANCH" parts.workflow.text
      && lib.hasInfix ''run "path:$PWD#fix"'' run
      && lib.hasInfix "nothing is published" run
    ) "its branches: what follows from their pins, then the check, nothing published")
    (is (
      !(nr.systemd.services ? nixlab-git-renovate)
      && !(nr.systemd.timers ? nixlab-git-renovate)
      && !((secretsOf noRenovate) ? nixlab-git-renovate)
      && lib.hasInfix "branches: [main]" nr.modules.gitServer.parts.workflow.text
      && nr.systemd.services ? nixlab-git-users
    ) "renovate.enable = false: no Renovate, no account or Secret of its own, main only")
    (is (saysIn "that's the lab's git server's Renovate account" (
      errorsOf (
        lib.recursiveUpdate overrides {
          users.renovate = {
            email = "r@example.org";
            displayName = "R";
          };
        }
      )
    )) "a user named like Renovate's account: refused")
    (is (
      withSso.nixidyEnv.config.nixlab.sso.clients.nixlab-git.redirectURIs == [
        "https://git.${baseVars.domain}/user/oauth2/sso/callback"
      ]
      && s.systemd.services ? nixlab-git-sso
      && lib.hasInfix "--key nixlab-git" s.systemd.services.nixlab-git-sso.script
      && lib.hasInfix "/.well-known/openid-configuration" s.systemd.services.nixlab-git-sso.script
      && lib.hasSuffix "/nixlab-git/sso-nixlab-git.yaml" (
        toString s.sops.secrets.nixlab-nixlab-git-sso-client-secret.sopsFile
      )
      && !(m.systemd.services ? nixlab-git-sso)
      && !(lab.nixidyEnv.config.nixlab.sso.clients ? nixlab-git)
    ) "with single sign-on (its provider on the node): an OIDC client and Forgejo's login through it")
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
      && r.port == 3031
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
    (is
      (
        w.modules.autoUpgrade.gate.args.repo == "git+file:///var/lib/nixlab-upgrade/verified.git"
        && w.modules.autoUpgrade.gate.args.branch == "checked"
        && lib.hasInfix "nixlab-verified-fetch" w.modules.autoUpgrade.gate.args.fetch
      )
      "the nightly upgrade builds the checked branch of it, from a local copy its signed tip is verified into"
    )
    (is
      (
        let
          signers = builtins.readFile m.services.comin.sshAllowedSignersPath;
          fetch = builtins.readFile w.modules.autoUpgrade.gate.args.fetch;
          sign = m.systemd.services.nixlab-git-sign;
        in
        signers == "nixlab namespaces=\"git\" ${baseVars.clusterSshKey}\n"
        && w.services.comin.sshAllowedSignersPath == m.services.comin.sshAllowedSignersPath
        && lib.hasInfix "verify-commit" fetch
        && lib.hasInfix "refs/nixlab/incoming" fetch
        && lib.hasInfix "commit-tree -S" sign.script
        && lib.hasInfix "user.signingkey=${m.sops.secrets.private_ssh_key.path}" sign.script
        && lib.hasInfix "refs/heads/checked-candidate" sign.script
        && lib.hasInfix "refs/heads/checked-candidate" run
        && !(lib.hasInfix "\"$head:refs/heads/checked\"" run)
        && m.systemd.timers ? nixlab-git-sign
        && !(w.systemd.services ? nixlab-git-sign)
      )
      "only commits signed with the cluster key are built: the check's pass signed onto the checked branch on its node (never by the runner), comin and the nightly upgrade checking it against vars.nix clusterSshKey"
    )
    (is (
      lab.nixidyEnv.config.nixidy.target.repository == url
    ) "Argo CD or Flux syncs the rendered branch from it")
    (is
      (
        lib.hasInfix "upstream=${lib.escapeShellArg baseVars.gitRepository}" setup
        && lib.hasInfix "repos/migrate" setup
        && lib.hasInfix "mirror: false, private: false" setup
        && lib.hasInfix ''new_branch_name: "checked-candidate", old_branch_name: "main"'' setup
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
    (is
      (
        let
          conf = builtins.readFile parts.readConf;
        in
        m.systemd.services.nixlab-git-read.serviceConfig.DynamicUser
        && lib.hasInfix "listen 3030;" conf
        && lib.hasInfix "location ~ \"^/homelab/lab(\\.git)?/info/refs$\"" conf
        && lib.hasInfix "if ($arg_service != \"git-upload-pack\") { return 403; }" conf
        && lib.hasInfix "location ~ \"^/homelab/lab(\\.git)?/git-upload-pack$\"" conf
        && lib.hasInfix "location / { return 403; }" conf
        && lib.hasInfix "proxy_pass http://127.0.0.1:3031;" conf
      )
      "on that port, a proxy lets through only git's fetches of the lab's repository (no web UI, API, login or push in clear text)"
    )
    (is (
      lib.hasInfix "ip saddr { 192.168.1.10, 192.168.1.11 } tcp dport 3031 accept" m.networking.firewall.extraInputRules
      && !(lib.any (lib.hasInfix "gitServer: not every node") m.warnings)
    ) "Forgejo itself (the gateway's way in) only for the lab's nodes")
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
