# The lab-hosted repository on its node (gitServer.node, default the first
# master), with gitServer.enable: a Forgejo of the lab's own, a core
# service like the gateway, not the catalog's (apps.forgejo is NixOS'
# services.forgejo; this is its own unit from the same package, so the two
# never share a user, a directory, a database, a port or a secret):
# - nixlab-git: Forgejo, as gitServer.user, its state under dir (kept
#   across reboots: /persist; backed up with per-app backups), SQLite, its
#   own app.ini and generated secrets, sign-ups closed, Forgejo Actions on,
#   on gitServer.webPort: the gateway's route (options.nix), open to the
#   lab's nodes only (their addresses: wherever the gateway, or its pod,
#   runs);
# - nixlab-git-read: on gitServer.port, the nodes' and the cluster's plain
#   HTTP way in, from lan.subnet only: a proxy (nginx) in front of Forgejo
#   that lets through only git's fetches of the lab's repository (its
#   info/refs for git-upload-pack, and git-upload-pack), everything else
#   refused: no web UI, no API, no login or push in clear text on the LAN;
# - nixlab-git-repository (retried until it works): its admin ("nixlab",
#   its password generated into dir), an organization (gitServer.owner),
#   and the repository in it, copied from gitRepository at the deploy that
#   turns gitServer on (every branch, the rendered one included, and tag;
#   checkedBranch starting at its main, which GitHub's CI checked) or
#   empty without one; public (anyone who reaches it may read it: its
#   secrets are encrypted, as on GitHub). Every boot it puts nixlab's
#   workflow (./workflow.nix) back if it's missing or changed, sets the
#   workflow's secret (the repository's URL with a token, for the check to
#   push the render), and registers the runner once (its UUID and token
#   kept in dir, persisted with Forgejo's database);
# - the runner (forgejo-runner, host mode, its own instance and user): jobs run on the
#   node itself with its Nix (./check.nix's nixlab-lab-check), one at a
#   time, niced, at idle I/O priority, under gitServer.check.memoryMax;
# - nixlab-git-users: an account for each of the lab's users (users.<name>,
#   through their contract: lib/catalog/users.nix sync, ./default.nix
#   userSteps), their first password the generated Secret
#   nixlab-git-user-<name>; admins Forgejo's admins (who may push), a user
#   no longer declared disabled, never deleted. And Renovate's account
#   (gitServer.renovate), which may push to the repository;
# - nixlab-git-sso (single sign-on, ./default.nix ssoOn): the login source
#   through the lab's provider, an account linked by its name;
# - nixlab-git-renovate (gitServer.renovate, on its timer): Renovate against
#   it, as its own account, with a token made from its generated password
#   for each run: niced, idle I/O, a memory limit and a timeout.
#
# A module of nixlab's top-level evaluation (modules/top-level.nix): its
# NixOS module, nixlab.modules.nixos.gitServer.
{
  nixlab.modules.nixos.gitServer =
    {
      lib,
      config,
      pkgs,
      utils,
      ...
    }:

    let
      inherit (config.nixlab.top) lab;
      inherit (lab) secretsDir;
      nixlab = lab.library;
      vars = lab.settings;
      inherit (vars._nixlab) derived;
      cfg = vars.gitServer;
      server = import ./. { inherit lib; };
      d = server.settingsOf nixlab vars;
      hostname = config.networking.hostName;
      here = d.enable && d.host == hostname;
      package = pkgs.forgejo-lts;
      inherit (server) user dir;
      ini = "${dir}/custom/conf/app.ini";
      # Its own Forgejo's CLI (never the app's: --work-path, --config).
      fj = pkgs.writeShellScriptBin "nixlab-git-forgejo" ''
        exec ${lib.getExe package} --work-path ${dir} --config ${ini} "$@"
      '';
      env = {
        USER = user;
        HOME = dir;
        FORGEJO_WORK_DIR = dir;
        FORGEJO_CUSTOM = "${dir}/custom";
      };
      globalSection = {
        APP_NAME = "nixlab: ${vars.domain}";
        RUN_USER = user;
        RUN_MODE = "prod";
        WORK_PATH = dir;
      };
      sections = {
        server = {
          DOMAIN = d.webHost;
          ROOT_URL = "https://${d.webHost}/";
          HTTP_ADDR = "0.0.0.0";
          HTTP_PORT = d.webPort;
          DISABLE_SSH = true;
          OFFLINE_MODE = true;
          APP_DATA_PATH = "${dir}/data";
        };
        database = {
          DB_TYPE = "sqlite3";
          PATH = "${dir}/data/forgejo.db";
        };
        repository.ROOT = "${dir}/repositories";
        security = {
          INSTALL_LOCK = true;
          SECRET_KEY = "@SECRET_KEY@";
          INTERNAL_TOKEN = "@INTERNAL_TOKEN@";
        };
        oauth2.JWT_SECRET = "@JWT_SECRET@";
        # No sign-ups: the lab's users' accounts are made for them (and,
        # with single sign-on, linked by their name when they first sign
        # in through it: its provider only knows the lab's users).
        service = {
          DISABLE_REGISTRATION = !ssoOn;
          ALLOW_ONLY_EXTERNAL_REGISTRATION = ssoOn;
        };
        session.COOKIE_SECURE = true;
        log = {
          MODE = "console";
          LEVEL = "Info";
        };
        actions.ENABLED = true;
        # gitRepository may be a git server in your LAN: its copy is made
        # by the admin only (nixlab-git-repository).
        migrations.ALLOW_LOCALNETWORKS = true;
      }
      // lib.optionalAttrs ssoOn {
        # Single sign-on: an account (the lab's user's, already made by
        # nixlab-git-users) linked by its name the first time they sign in.
        oauth2_client = {
          ENABLE_AUTO_REGISTRATION = true;
          USERNAME = "nickname";
          ACCOUNT_LINKING = "auto";
          OPENID_CONNECT_SCOPES = "openid profile email";
        };
      };
      iniTemplate = (pkgs.formats.iniWithGlobalSection { }).generate "app.ini" {
        inherit globalSection sections;
      };
      check = import ./check.nix {
        inherit lib pkgs;
        nix = config.nix.package;
        inherit (server) mainBranch varsFile;
        inherit (vars) renderedBranch;
        candidateBranch = publishBranch;
        inherit (cfg.check) timeoutMinutes;
        committer = {
          name = "nixlab";
          email = "nixlab@${hostname}";
        };
        inherit (config.modules.gitServer) check;
        inherit fixBranches;
      };
      # Renovate's branches: checked like main, after what follows from
      # their pins (nix run .#fix).
      fixBranches = if cfg.renovate.enable then renovate.branchPrefix else null;
      workflow = import ./workflow.nix {
        inherit (server) runnerLabel mainBranch;
        inherit fixBranches;
      };
      # (nixpkgs' unit for the instance: its name escaped.)
      runner = "forgejo-runner-${utils.escapeSystemdPath server.runnerLabel}";
      api = "http://127.0.0.1:${toString d.webPort}/api/v1";
      inherit (server) adminName;
      passwordFile = "${dir}/admin-password";
      repoApi = "${api}/repos/${cfg.owner}/${cfg.name}";
      workflowFile = pkgs.writeText "nixlab.yml" workflow.text;
      tokenFile = "${server.dir}/token";
      # Where a commit that passed goes: candidateBranch, signed onto the
      # checked branch by nixlab-git-sign, when the nodes verify it
      # (./verified.nix: a cluster key to sign with); else the checked
      # branch itself.
      publishBranch = if server.verified.enabled vars then d.candidateBranch else cfg.checkedBranch;
      # The runner's registration (made once through Forgejo's API), in dir:
      # kept across reboots with Forgejo's own database, so a reboot never
      # registers it again or leaves a stale runner behind. (The runner's
      # own StateDirectory only holds job workspaces and caches.)
      runnerUuid = "${dir}/runner-uuid";
      runnerToken = "${dir}/runner-token";
      runnerUser = "${user}-runner";

      # Who reaches Forgejo itself (webPort): the gateway, from whichever
      # node it (or its pod, masqueraded as its node) runs on: the lab's
      # nodes, by their addresses. A node without one can't be named: then
      # lan.subnet, with a warning.
      nodeAddresses = map (n: n.address or null) (nixlab.nodes.all vars);
      everyNodeAddressed = !(lib.elem null nodeAddresses);
      webSources =
        (if everyNodeAddressed then lib.unique nodeAddresses else [ vars.lan.subnet ])
        ++ config.modules.gitServer.extraWebSources;
      # The read side (port): git's fetches of the lab's repository only.
      readPath = "/${cfg.owner}/${cfg.name}(\\.git)?";
      upstreamUrl = "http://127.0.0.1:${toString d.webPort}";
      readConf = pkgs.writeText "nixlab-git-read.conf" ''
        daemon off;
        worker_processes 1;
        pid /run/nixlab-git-read/nginx.pid;
        error_log stderr;
        events { worker_connections 256; }
        http {
          access_log off;
          client_body_temp_path /run/nixlab-git-read/body;
          proxy_temp_path /run/nixlab-git-read/proxy;
          fastcgi_temp_path /run/nixlab-git-read/fastcgi;
          uwsgi_temp_path /run/nixlab-git-read/uwsgi;
          scgi_temp_path /run/nixlab-git-read/scgi;
          client_max_body_size 0;
          server {
            listen ${toString d.port};
            location ~ "^${readPath}/info/refs$" {
              if ($arg_service != "git-upload-pack") { return 403; }
              limit_except GET { deny all; }
              proxy_pass ${upstreamUrl};
            }
            location ~ "^${readPath}/git-upload-pack$" {
              limit_except POST { deny all; }
              proxy_request_buffering off;
              proxy_buffering off;
              proxy_pass ${upstreamUrl};
            }
            location / { return 403; }
          }
        }
      '';

      # Its generated Secrets on the node (./render.nix declares them):
      # sops-nix's copies, root's, each read by its unit with
      # LoadCredential under its secret's name.
      people = nixlab.catalog.users;
      catalogSecrets = nixlab.catalog.secrets;
      secrets = server.secretsOf nixlab vars;
      sopsName = secret: catalogSecrets.sopsName server.app secret people.secretKey;
      credential = secret: "${secret}:${config.sops.secrets.${sopsName secret}.path}";
      haveSecrets = secretsDir != null;
      # The lab's people, as the users' contract runs their steps.
      peopleHere = lib.mapAttrs (n: u: {
        inherit (u) email displayName admin;
        passwordFile = ''"$CREDENTIALS_DIRECTORY/${people.secretOf n}"'';
      }) (vars.users or { });

      # Single sign-on.
      ssoOn = server.ssoOn nixlab derived;
      ssoSops = "nixlab-${server.app}-sso-client-secret";

      # Renovate.
      inherit (server) renovate;
      renovateOn = cfg.renovate.enable && haveSecrets;
      renovateUser = renovate.unit;
      renovateDir = "/var/lib/${renovate.unit}";
    in
    {
      options.modules.gitServer.extraWebSources = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        internal = true;
        description = "VM tests: more addresses let in to Forgejo itself (gitServer.webPort) than the lab's nodes' (a laptop pushing without a gateway in the test).";
      };
      options.modules.gitServer.check = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        internal = true;
        description = "VM tests: a stand-in for the check (./check.nix check: the render and the nodes' evaluation need the lab's flake inputs, which a VM test doesn't have). null: the real one.";
      };
      # (For the tests: the check, the workflow.)
      options.modules.gitServer.parts = lib.mkOption {
        type = lib.types.raw;
        readOnly = true;
        internal = true;
        default = {
          inherit
            check
            workflow
            runner
            readConf
            ;
          users = {
            people = peopleHere;
            inherit (server) userSteps;
          };
          registration = [
            runnerUuid
            runnerToken
          ];
        };
      };

      config = lib.mkIf here {
        users.users.${user} = {
          isSystemUser = true;
          group = user;
          home = dir;
        };
        users.groups.${user} = { };
        nixlab.persist.directories.${dir} = {
          inherit user;
          group = user;
          mode = "0750";
        };
        environment.systemPackages = [ fj ];

        systemd.services.nixlab-git = {
          description = "nixlab: the lab's own Forgejo (gitServer)";
          after = [ "network.target" ];
          wantedBy = [ "multi-user.target" ];
          path = [
            package
            pkgs.git
          ];
          environment = env;
          preStart = ''
            umask 077
            mkdir -p ${dir}/custom/conf ${dir}/data ${dir}/repositories
            for s in SECRET_KEY INTERNAL_TOKEN JWT_SECRET; do
              [ -s ${dir}/custom/conf/$s ] || ${lib.getExe package} generate secret $s >${dir}/custom/conf/$s
            done
            cp -f ${iniTemplate} ${ini}
            chmod u+w ${ini}
            for s in SECRET_KEY INTERNAL_TOKEN JWT_SECRET; do
              sed -i "s|@$s@|$(cat ${dir}/custom/conf/$s)|" ${ini}
            done
            ${lib.getExe fj} migrate
          '';
          serviceConfig = {
            User = user;
            Group = user;
            WorkingDirectory = dir;
            ExecStart = "${lib.getExe fj} web";
            Restart = "always";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            ReadWritePaths = [ dir ];
          };
        };

        systemd.services.nixlab-git-repository = {
          description = "nixlab: the lab-hosted repository in Forgejo (gitServer)";
          after = [
            "nixlab-git.service"
            "network-online.target"
          ];
          requires = [ "nixlab-git.service" ];
          wants = [ "network-online.target" ];
          wantedBy = [ "multi-user.target" ];
          path = [
            fj
            pkgs.gnugrep
            pkgs.curl
            pkgs.jq
            pkgs.coreutils
            pkgs.gawk
          ];
          environment = env;
          unitConfig.StartLimitIntervalSec = 0;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            User = user;
            Group = user;
            # Until gitRepository answers (and Forgejo's first admin is made).
            Restart = "on-failure";
            RestartSec = 30;
          };
          script = ''
            set -euo pipefail
            upstream=${lib.escapeShellArg (toString d.upstream)}
            for _ in $(seq 60); do curl -sf ${api}/version >/dev/null && break; sleep 2; done
            admin=${adminName}
            umask 077
            [ -s ${passwordFile} ] || head -c 18 /dev/urandom | base64 | tr -d '/+=' >${passwordFile}
            if ! nixlab-git-forgejo admin user list --admin | awk 'NR > 1 { print $2 }' | grep -qx "$admin"; then
              nixlab-git-forgejo admin user create --admin --username "$admin" --email "$admin@${d.webHost}" \
                --password "$(cat ${passwordFile})" --must-change-password=false
            fi
            # A token of the first admin's, kept (made again when it stops working).
            token=$(cat ${tokenFile} 2>/dev/null || true)
            if [ -z "$token" ] || ! curl -sf -H "Authorization: token $token" ${api}/user >/dev/null; then
              token=$(nixlab-git-forgejo admin user generate-access-token --username "$admin" \
                --token-name "nixlab-git-$(date +%s)" --scopes write:repository,write:organization,write:admin,read:user --raw)
              printf '%s' "$token" >${tokenFile}
            fi
            call() { curl -sf -H "Authorization: token $token" -H "Content-Type: application/json" "$@"; }

            curl -sf ${api}/orgs/${cfg.owner} >/dev/null \
              || jq -n --arg o ${cfg.owner} '{username: $o, visibility: "public"}' | call -X POST -d @- ${api}/orgs >/dev/null
            if ! curl -sf ${repoApi} >/dev/null; then
              if [ -n "$upstream" ]; then
                echo "Copying $upstream into Forgejo as ${cfg.owner}/${cfg.name} (every branch and tag)"
                jq -n --arg url "$upstream" '{clone_addr: $url, repo_name: "${cfg.name}", repo_owner: "${cfg.owner}", mirror: false, private: false, service: "git"}' \
                  | call -X POST -d @- ${api}/repos/migrate >/dev/null \
                  || { echo "Couldn't copy $upstream yet: trying again in 30 seconds" >&2; exit 1; }
                # Its main was checked by its own CI: where the nodes start
                # (signed onto the checked branch by nixlab-git-sign).
                jq -n '{new_branch_name: "${publishBranch}", old_branch_name: "${server.mainBranch}"}' \
                  | call -X POST -d @- ${repoApi}/branches >/dev/null || true
              else
                jq -n '{name: "${cfg.name}", private: false, default_branch: "${server.mainBranch}"}' \
                  | call -X POST -d @- ${api}/orgs/${cfg.owner}/repos >/dev/null
              fi
            fi
            jq -n '{has_actions: true}' | call -X PATCH -d @- ${repoApi} >/dev/null

            # The workflow's secret: where the check clones and pushes.
            jq -n --arg v "http://$admin:$token@127.0.0.1:${toString d.webPort}/${cfg.owner}/${cfg.name}.git" '{data: $v}' \
              | call -X PUT -d @- ${repoApi}/actions/secrets/NIXLAB_REPOSITORY >/dev/null

            # nixlab's workflow in the repository (once it has a main).
            if curl -sf ${repoApi}/branches/${server.mainBranch} >/dev/null; then
              want=$(base64 -w0 ${workflowFile})
              have=$(call "${repoApi}/contents/${workflow.file}?ref=${server.mainBranch}" || true)
              if [ -z "$have" ]; then
                jq -n --arg c "$want" '{content: $c, branch: "${server.mainBranch}", message: "ci: nixlab'"'"'s check on Forgejo Actions"}' \
                  | call -X POST -d @- "${repoApi}/contents/${workflow.file}" >/dev/null
              elif [ "$(printf '%s' "$have" | jq -r .content | tr -d '\n')" != "$want" ]; then
                sha=$(printf '%s' "$have" | jq -r .sha)
                jq -n --arg c "$want" --arg s "$sha" '{content: $c, sha: $s, branch: "${server.mainBranch}", message: "ci: nixlab'"'"'s check on Forgejo Actions"}' \
                  | call -X PUT -d @- "${repoApi}/contents/${workflow.file}" >/dev/null
              fi
            fi

            # The runner's registration.
            if [ ! -s ${runnerUuid} ] || [ ! -s ${runnerToken} ]; then
              reg=$(jq -n --arg n ${lib.escapeShellArg hostname} '{name: $n, ephemeral: false}' | call -X POST -d @- ${api}/admin/actions/runners)
              printf '%s' "$reg" | jq -r .uuid >${runnerUuid}
              printf '%s' "$reg" | jq -r .token >${runnerToken}
            fi
          '';
        };

        services.forgejo-runner.instances.${server.runnerLabel} = {
          enable = true;
          settings = {
            runner = {
              labels = [ "${server.runnerLabel}:host" ];
              capacity = 1;
              timeout = "${toString (cfg.check.timeoutMinutes + 5)}m";
            };
            server.connections.default = {
              url = "http://127.0.0.1:${toString d.webPort}";
              uuid = "@UUID@";
            };
          };
          secrets.server.connections.default.token_url = runnerToken;
          hostPackages = [
            pkgs.bash
            pkgs.coreutils
            pkgs.git
            config.nix.package
            check.run
          ];
        };
        systemd.services.${runner} = {
          after = [ "nixlab-git-repository.service" ];
          wants = [ "nixlab-git-repository.service" ];
          unitConfig.StartLimitIntervalSec = 0;
          # Its UUID into its config (nixpkgs' module takes the token from a
          # file, not the UUID yet: its own NixOS test does the same).
          preStart = ''
            cp -f ${config.services.forgejo-runner.instances.${server.runnerLabel}.configFile} ./config.yaml
            chmod u+w ./config.yaml
            ${lib.getExe pkgs.replace-secret} "@UUID@" "$CREDENTIALS_DIRECTORY/UUID" ./config.yaml
          '';
          serviceConfig = {
            ExecStart = lib.mkForce "${lib.getExe config.services.forgejo-runner.package} daemon --config ./config.yaml";
            LoadCredential = [ "UUID:${runnerUuid}" ];
            User = runnerUser;
            RestartSec = lib.mkForce 30;
            Nice = 19;
            IOSchedulingClass = "idle";
            MemoryMax = cfg.check.memoryMax;
          };
        };
        # The check builds with the node's Nix (its daemon lets only the
        # admin in otherwise: modules/nixos/base/nix.nix).
        nix.settings.allowed-users = [ runnerUser ] ++ lib.optional renovateOn renovateUser;

        # Its generated Secrets (./render.nix), from the same secrets/k8s/
        # files the cluster gets.
        sops.secrets = lib.mkIf haveSecrets (
          lib.mapAttrs' (
            secret: _:
            lib.nameValuePair (sopsName secret) {
              sopsFile = secretsDir + "/${server.app}/${catalogSecrets.secretName server.app secret}.yaml";
              format = "yaml";
              key = "stringData/${people.secretKey}";
            }
          ) secrets
          // lib.optionalAttrs ssoOn {
            ${ssoSops} = {
              sopsFile = secretsDir + "/${server.app}/${derived.sso.secretName server.app}.yaml";
              format = "yaml";
              key = "stringData/client-secret";
            };
          }
        );

        # The lab's users' accounts (users.nix sync, with ./default.nix's
        # userSteps), and Renovate's: at every deploy that changes them, and
        # at boot.
        # The checked branch: each commit that passed (candidateBranch),
        # signed with the cluster SSH key (secrets.yaml private_ssh_key;
        # its public half, vars.nix clusterSshKey, is what the nodes check:
        # ./verified.nix), as a commit of its own with the same tree. Not in
        # the check itself: the runner's jobs never get that key, which
        # also logs in to every node.
        systemd.services.nixlab-git-sign = lib.mkIf (haveSecrets && server.verified.enabled vars) {
          description = "nixlab: sign what passed the check onto the checked branch (gitServer)";
          after = [ "nixlab-git-repository.service" ];
          path = [
            pkgs.git
            pkgs.openssh
            pkgs.coreutils
          ];
          serviceConfig = {
            Type = "oneshot";
            StateDirectory = "nixlab-git-sign";
          };
          script = ''
            set -euo pipefail
            [ -s ${tokenFile} ] || exit 0
            url=http://127.0.0.1:${toString d.webPort}/${cfg.owner}/${cfg.name}.git
            # Its token as git's config from the environment, never an argument.
            export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraHeader
            GIT_CONFIG_VALUE_0="Authorization: token $(cat ${tokenFile})"
            export GIT_CONFIG_VALUE_0
            work=/var/lib/nixlab-git-sign/work.git
            [ -d "$work/objects" ] || git init -q --bare "$work"
            cand=$(git ls-remote "$url" refs/heads/${d.candidateBranch} | cut -f1)
            [ -n "$cand" ] || exit 0
            if git -C "$work" fetch -q "$url" "+refs/heads/${cfg.checkedBranch}:refs/nixlab/checked" 2>/dev/null \
              && [ "$(git -C "$work" rev-parse -q --verify "refs/nixlab/checked^" || true)" = "$cand" ]; then
              exit 0
            fi
            git -C "$work" fetch -q "$url" "+refs/heads/${d.candidateBranch}:refs/nixlab/candidate"
            export GIT_AUTHOR_NAME=nixlab GIT_AUTHOR_EMAIL=nixlab@${hostname}
            export GIT_COMMITTER_NAME=nixlab GIT_COMMITTER_EMAIL=nixlab@${hostname}
            signed=$(git -C "$work" -c gpg.format=ssh -c user.signingkey=${config.sops.secrets.private_ssh_key.path} \
              commit-tree -S "$cand^{tree}" -p "$cand" -m "checked: ''${cand:0:7}, signed for the nodes")
            git -C "$work" push -q -f "$url" "$signed:refs/heads/${cfg.checkedBranch}"
            echo "nixlab: ''${cand:0:7} signed onto ${cfg.checkedBranch} (''${signed:0:7})"
          '';
        };
        systemd.timers.nixlab-git-sign = lib.mkIf (haveSecrets && server.verified.enabled vars) {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "1min";
            OnUnitActiveSec = "20s";
          };
        };

        systemd.services.nixlab-git-users = lib.mkIf haveSecrets {
          description = "nixlab: the lab's users' accounts in its own Forgejo (gitServer)";
          after = [ "nixlab-git-repository.service" ];
          requires = [ "nixlab-git-repository.service" ];
          wantedBy = [ "multi-user.target" ];
          path = [
            fj
            pkgs.curl
            pkgs.jq
            pkgs.coreutils
            pkgs.gnugrep
          ];
          environment = env;
          unitConfig.StartLimitIntervalSec = 0;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            User = user;
            Group = user;
            LoadCredential = map credential (lib.attrNames secrets);
            Restart = "on-failure";
            RestartSec = 30;
          };
          script = ''
            set -euo pipefail
            api=${api}
            token=$(cat ${tokenFile})
            call() { curl -sf -H "Authorization: token $token" -H "Content-Type: application/json" "$@"; }
            nixlab_users_state=${server.usersState}
            ${people.sync peopleHere server.userSteps}
            ${lib.optionalString cfg.renovate.enable ''
              # Renovate's account: made once, with its generated password;
              # it may push to the repository (its branches, and merging
              # what may merge by itself).
              name=${renovate.account}
              if ! call "$api/users/$name" >/dev/null; then
                nixlab-git-forgejo admin user create --username "$name" --email "$name@${d.webHost}" \
                  --password "$(cat "$CREDENTIALS_DIRECTORY/${renovate.secret}")" --must-change-password=false
              fi
              jq -n '{permission: "write"}' | call -X PUT -d @- "${repoApi}/collaborators/$name" >/dev/null
            ''}
          '';
        };

        # Single sign-on: the login source through the lab's provider, added
        # or updated at every start (Forgejo has no setting for it), as the
        # catalog's Forgejo does. Until the provider answers, it fails and
        # tries again.
        systemd.services.nixlab-git-sso = lib.mkIf (ssoOn && haveSecrets) {
          description = "nixlab: single sign-on for its own Forgejo (gitServer)";
          after = [ "nixlab-git.service" ];
          requires = [ "nixlab-git.service" ];
          wantedBy = [ "multi-user.target" ];
          path = [
            fj
            pkgs.gawk
            pkgs.coreutils
          ];
          environment = env;
          unitConfig.StartLimitIntervalSec = 0;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            User = user;
            Group = user;
            LoadCredential = "client-secret:${config.sops.secrets.${ssoSops}.path}";
            Restart = "on-failure";
            RestartSec = 30;
          };
          script = ''
            set -euo pipefail
            set -- --name ${server.ssoSource} --provider openidConnect --key ${server.app} \
              --secret "$(cat "$CREDENTIALS_DIRECTORY/client-secret")" \
              --auto-discover-url ${lib.escapeShellArg "${derived.sso.issuer server.app}/.well-known/openid-configuration"} \
              --scopes openid --scopes profile --scopes email
            id=$(nixlab-git-forgejo admin auth list | awk '$2 == "${server.ssoSource}" { print $1 }')
            if [ -n "$id" ]; then
              nixlab-git-forgejo admin auth update-oauth --id "$id" "$@"
            else
              nixlab-git-forgejo admin auth add-oauth "$@"
            fi
          '';
        };

        # Renovate (gitServer.renovate): against this Forgejo, as its own
        # account, on its timer, with the lab's renovate.json5 (nixlab's
        # preset: what merges by itself once its check passes, and what
        # waits for you). It merges those itself, at a later run, once
        # Forgejo Actions reports the check passed (platformAutomerge off:
        # it reads the commit's status, no branch protection needed). Its
        # token is made from its generated password for each run (Forgejo
        # makes tokens itself), the last one dropped. Tools from the node
        # (Nix for flake.lock).
        users.users.${renovateUser} = lib.mkIf renovateOn {
          isSystemUser = true;
          group = renovateUser;
          home = renovateDir;
        };
        users.groups.${renovateUser} = lib.mkIf renovateOn { };
        systemd.services.${renovate.unit} = lib.mkIf renovateOn {
          description = "nixlab: Renovate against the lab's own Forgejo (gitServer.renovate)";
          after = [
            "nixlab-git-users.service"
            "network-online.target"
          ];
          wants = [ "network-online.target" ];
          requires = [ "nixlab-git.service" ];
          path = [
            pkgs.renovate
            pkgs.git
            config.nix.package
            pkgs.curl
            pkgs.jq
            pkgs.coreutils
          ];
          environment = {
            HOME = renovateDir;
            RENOVATE_PLATFORM = "forgejo";
            RENOVATE_ENDPOINT = "${api}/";
            # Git through the same address (not ROOT_URL's, the gateway's).
            RENOVATE_GIT_URL = "endpoint";
            RENOVATE_REPOSITORIES = "${cfg.owner}/${cfg.name}";
            RENOVATE_GIT_AUTHOR = "Renovate <${renovate.account}@${d.webHost}>";
            RENOVATE_ONBOARDING = "false";
            RENOVATE_REQUIRE_CONFIG = "required";
            RENOVATE_PLATFORM_AUTOMERGE = "false";
            RENOVATE_BRANCH_PREFIX = renovate.branchPrefix;
            RENOVATE_BINARY_SOURCE = "global";
            RENOVATE_BASE_DIR = renovateDir;
            LOG_LEVEL = "info";
          };
          serviceConfig = {
            Type = "oneshot";
            User = renovateUser;
            Group = renovateUser;
            StateDirectory = renovate.unit;
            LoadCredential = credential renovate.secret;
            Nice = 19;
            IOSchedulingClass = "idle";
            MemoryMax = cfg.renovate.memoryMax;
            TimeoutStartSec = "${toString cfg.renovate.timeoutMinutes}min";
          };
          script = ''
            set -euo pipefail
            account=${renovate.account}
            # Its password from a file, never on a command line.
            auth() { printf 'user = "%s:%s"\n' "$account" "$(cat "$CREDENTIALS_DIRECTORY/${renovate.secret}")"; }
            as() { curl -sf -K <(auth) -H "Content-Type: application/json" "$@"; }
            name="renovate-$(date +%s)"
            token=$(jq -n --arg n "$name" '{name: $n, scopes: $ARGS.positional}' --args ${lib.escapeShellArgs renovate.scopes} \
              | as -d @- "${api}/users/$account/tokens" | jq -r .sha1)
            as "${api}/users/$account/tokens" | jq -r '.[].name' | while read -r old; do
              [ "$old" = "$name" ] || as -X DELETE "${api}/users/$account/tokens/$old" >/dev/null
            done
            RENOVATE_TOKEN=$token exec renovate
          '';
        };
        systemd.timers.${renovate.unit} = lib.mkIf renovateOn {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = cfg.renovate.schedule;
            Persistent = true;
          };
        };

        # lib.mkOrder config.nixlab.order.native: explicit merge order
        # (lib/helpers/order.nix) for extraInputRules, written from several
        # files. Forgejo's plain HTTP port for your LAN (the nodes masquerade
        # their pods' traffic as their own; the node's own pods come in on
        # the trusted interfaces).
        networking.firewall.extraInputRules = lib.mkOrder (config.nixlab.order.native + 5) ''
          ip saddr ${vars.lan.subnet} tcp dport ${toString d.port} accept
          ip saddr { ${lib.concatStringsSep ", " webSources} } tcp dport ${toString d.webPort} accept
        '';
        warnings =
          lib.optional (!everyNodeAddressed)
            "nixlab: gitServer: not every node has its fixed address (nodes.<name>.address), so Forgejo itself (gitServer.webPort: its web UI, API and pushes, plain HTTP) is open to all of lan.subnet, not only the nodes the gateway runs on. Give each node its address.";

        # The read side: git's fetches of the lab's repository, nothing else.
        systemd.services.nixlab-git-read = {
          description = "nixlab: the lab-hosted repository, read-only, for the nodes and the cluster (gitServer.port)";
          after = [ "network.target" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            ExecStart = "${lib.getExe pkgs.nginx} -e stderr -c ${readConf}";
            DynamicUser = true;
            RuntimeDirectory = "nixlab-git-read";
            Restart = "always";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
          };
        };
      };
    };
}
