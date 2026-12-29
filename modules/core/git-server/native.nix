# The lab-hosted repository on its node (gitServer.node, default the first
# master), with gitServer.enable: a Forgejo of the lab's own, a core
# service like the gateway, not the catalog's (apps.forgejo is NixOS'
# services.forgejo; this is its own unit from the same package, so the two
# never share a user, a directory, a database, a port or a secret):
# - nixlab-git: Forgejo, as gitServer.user, its state under dir (kept
#   across reboots: /persist; backed up with per-app backups), SQLite, its
#   own app.ini and generated secrets, sign-ups closed, Forgejo Actions on,
#   on gitServer.port: the gateway's route (options.nix) and the nodes' and
#   the cluster's plain HTTP way in, from lan.subnet only;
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
#   time, niced, at idle I/O priority, under gitServer.check.memoryMax.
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
      vars = lab.settings;
      cfg = vars.gitServer;
      server = import ./. { inherit lib; };
      d = server.settingsOf lab.library vars;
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
          HTTP_PORT = d.port;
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
        service.DISABLE_REGISTRATION = true;
        session.COOKIE_SECURE = true;
        log = {
          MODE = "console";
          LEVEL = "Info";
        };
        actions.ENABLED = true;
        # gitRepository may be a git server in your LAN: its copy is made
        # by the admin only (nixlab-git-repository).
        migrations.ALLOW_LOCALNETWORKS = true;
      };
      iniTemplate = (pkgs.formats.iniWithGlobalSection { }).generate "app.ini" {
        inherit globalSection sections;
      };
      check = import ./check.nix {
        inherit lib pkgs;
        nix = config.nix.package;
        inherit (server) mainBranch varsFile;
        inherit (vars) renderedBranch;
        inherit (cfg) checkedBranch;
        inherit (cfg.check) timeoutMinutes;
        committer = {
          name = "nixlab";
          email = "nixlab@${hostname}";
        };
        inherit (config.modules.gitServer) check;
      };
      workflow = import ./workflow.nix { inherit (server) runnerLabel mainBranch; };
      # (nixpkgs' unit for the instance: its name escaped.)
      runner = "forgejo-runner-${utils.escapeSystemdPath server.runnerLabel}";
      api = "http://127.0.0.1:${toString d.port}/api/v1";
      adminName = "nixlab";
      passwordFile = "${dir}/admin-password";
      repoApi = "${api}/repos/${cfg.owner}/${cfg.name}";
      workflowFile = pkgs.writeText "nixlab.yml" workflow.text;
      tokenFile = "${server.dir}/token";
      # The runner's registration (made once through Forgejo's API), in dir:
      # kept across reboots with Forgejo's own database, so a reboot never
      # registers it again or leaves a stale runner behind. (The runner's
      # own StateDirectory only holds job workspaces and caches.)
      runnerUuid = "${dir}/runner-uuid";
      runnerToken = "${dir}/runner-token";
      runnerUser = "${user}-runner";
    in
    {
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
          inherit check workflow runner;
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
                # Its main was checked by its own CI: where the nodes start.
                jq -n '{new_branch_name: "${cfg.checkedBranch}", old_branch_name: "${server.mainBranch}"}' \
                  | call -X POST -d @- ${repoApi}/branches >/dev/null || true
              else
                jq -n '{name: "${cfg.name}", private: false, default_branch: "${server.mainBranch}"}' \
                  | call -X POST -d @- ${api}/orgs/${cfg.owner}/repos >/dev/null
              fi
            fi
            jq -n '{has_actions: true}' | call -X PATCH -d @- ${repoApi} >/dev/null

            # The workflow's secret: where the check clones and pushes.
            jq -n --arg v "http://$admin:$token@127.0.0.1:${toString d.port}/${cfg.owner}/${cfg.name}.git" '{data: $v}' \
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
              url = "http://127.0.0.1:${toString d.port}";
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
        nix.settings.allowed-users = [ runnerUser ];

        # lib.mkOrder config.nixlab.order.native: explicit merge order
        # (lib/helpers/order.nix) for extraInputRules, written from several
        # files. Forgejo's plain HTTP port for your LAN (the nodes masquerade
        # their pods' traffic as their own; the node's own pods come in on
        # the trusted interfaces).
        networking.firewall.extraInputRules = lib.mkOrder (config.nixlab.order.native + 5) ''
          ip saddr ${vars.lan.subnet} tcp dport ${toString d.port} accept
        '';
      };
    };
}
