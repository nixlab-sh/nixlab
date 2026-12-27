# The lab-hosted repository on its node (gitServer.node, default the first
# master), with gitServer.enable:
# - the push side: SSH as gitServer.user, with your key (clusterSshKey) and
#   nothing but git's own commands (git-shell, no shell, no forwarding);
# - the repository: a bare one under dir (./default.nix), kept across
#   reboots (/persist), created empty on the first boot (main its default
#   branch), its hooks nixlab's (./hooks.nix: the check before a push to
#   main is taken, the render into renderedBranch after);
# - the read side: gitRepository, git's smart HTTP, read-only
#   (./git-http.py), on gitServer.port, which only lan.subnet reaches: the
#   nodes' upgrades (autoUpgrade, nixlab upgrade) and Argo CD or Flux read
#   it there, without credentials.
#
# A module of nixlab's top-level evaluation (modules/top-level.nix): its
# NixOS module, nixlab.modules.nixos.gitServer.
{
  nixlab.modules.nixos.gitServer =
    {
      lib,
      config,
      pkgs,
      ...
    }:

    let
      inherit (config.nixlab.top) lab;
      vars = lab.settings;
      cfg = vars.gitServer;
      server = import ./. { inherit lib; };
      d = server.settingsOf lab.library.nodes vars;
      hostname = config.networking.hostName;
      here = d.enable && d.host == hostname;
      hooks = import ./hooks.nix {
        inherit lib pkgs;
        nix = config.nix.package;
        inherit (server) mainBranch;
        inherit (vars) renderedBranch;
        inherit (cfg.check) timeoutMinutes;
        committer = {
          name = "nixlab";
          email = "${cfg.user}@${hostname}";
        };
        inherit (config.modules.gitServer) check;
      };
    in
    {
      options.modules.gitServer.check = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        internal = true;
        description = "VM tests: a stand-in for the check a push to main goes through (./hooks.nix check: the render and the nodes' evaluation need the lab's flake inputs, which a VM test doesn't have). null: the real one.";
      };
      # (For the tests: the hooks.)
      options.modules.gitServer.hooks = lib.mkOption {
        type = lib.types.raw;
        readOnly = true;
        internal = true;
        default = hooks;
      };

      config = lib.mkIf here {
        users.users.${cfg.user} = {
          isSystemUser = true;
          group = cfg.user;
          home = d.dir;
          # git-shell, forced for the key below: git's own commands only.
          useDefaultShell = true;
          openssh.authorizedKeys.keys = [
            ''command="${pkgs.git}/bin/git-shell -c \"$SSH_ORIGINAL_COMMAND\"",restrict ${vars.clusterSshKey}''
          ];
        };
        users.groups.${cfg.user} = { };
        # The check builds the render with the node's Nix (its daemon lets
        # only the admin in otherwise: modules/nixos/base/nix.nix).
        nix.settings.allowed-users = [ cfg.user ];

        nixlab.persist.directories.${d.dir} = {
          inherit (cfg) user;
          group = cfg.user;
          mode = "0750";
        };
        systemd.tmpfiles.rules = [ "d ${d.dir} 0750 ${cfg.user} ${cfg.user} -" ];

        # The repository, created once; its hooks (and settings) every boot,
        # so a new nixlab's hooks take over at its switch.
        systemd.services.nixlab-git-repository = {
          description = "nixlab: the lab-hosted repository (gitServer)";
          wantedBy = [ "multi-user.target" ];
          path = [ pkgs.git ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            User = cfg.user;
            Group = cfg.user;
          };
          script = ''
            repo=${lib.escapeShellArg d.repoDir}
            [ -d "$repo" ] || git init -q --bare -b ${server.mainBranch} "$repo"
            git -C "$repo" config core.hooksPath ${hooks.dir}
            # main is what the nodes upgrade from: never deleted.
            git -C "$repo" config receive.denyDeletes true
            # The read side lists it (git http-backend).
            git -C "$repo" config http.receivepack false
          '';
        };

        systemd.services.nixlab-git-http = {
          description = "nixlab: the lab-hosted repository, read-only over HTTP (gitRepository)";
          wantedBy = [ "multi-user.target" ];
          after = [
            "network.target"
            "nixlab-git-repository.service"
          ];
          requires = [ "nixlab-git-repository.service" ];
          path = [ pkgs.git ];
          serviceConfig = {
            User = cfg.user;
            Group = cfg.user;
            ExecStart = "${pkgs.python3.interpreter} ${./git-http.py} ${d.dir} ${toString cfg.port}";
            Restart = "always";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ReadOnlyPaths = [ d.dir ];
            PrivateTmp = true;
          };
        };

        # lib.mkOrder config.nixlab.order.native: explicit merge order
        # (lib/helpers/order.nix) for extraInputRules, written from several
        # files. Your LAN only (the nodes masquerade their pods' traffic as
        # their own; the node's own pods come in on the trusted interfaces).
        networking.firewall.extraInputRules = lib.mkOrder (config.nixlab.order.native + 5) ''
          ip saddr ${vars.lan.subnet} tcp dport ${toString cfg.port} accept
        '';
      };
    };
}
