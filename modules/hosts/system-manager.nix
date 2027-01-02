# A host's system (vars.nix hosts.<name>): the native apps whose node is its
# hostname, as a NixOS node runs them (modules/nixos/native/apps: their
# NixOS forms or Podman containers, their Secrets through sops-nix with the
# host's own age key, their per-app backups and handovers), lifted onto it
# (./lift.nix) and activated by system-manager beside what's already
# there; and its nightly upgrade, like a node's. Nothing else of nixlab's:
# no disko, impermanence, boot loader, kernel, users of yours, SSH,
# firewall or Nix settings (system-manager leaves those alone unless told
# to, and nothing here tells it). The flake's systemConfigs.<name>
# (mkNixlab), deployed by nixlab deploy-host (tools/nodes/deploy-host.nix).
{
  lib,
  # The flake's inputs: system-manager (makeSystemConfig), sops-nix.
  inputs,
  # The shared library (lib/): nodes (the upgrade's time), order.
  nixlab,
}:

let
  lift = import ./lift.nix { inherit lib; };
  paths = import ./paths.nix;
in
{
  # { system; secretFiles; }: its system-manager configuration, and the
  # Secrets its apps read (each <namespace>/<name>.yaml, as under
  # secrets/k8s/): its own copies, under top.lab.secretsDir
  # (secrets/hosts/<name>/, nixlab secrets sync-hosts), are what it decrypts.
  forHost =
    {
      # Its key in hosts, and its settings (hosts.<name>).
      name,
      host,
      # The native apps running on it (nixlab.nativeApps whose node is its
      # hostname), refused already where they ask for what a host doesn't
      # have (./refusals.nix, through nixlab.nativeAppErrors).
      apps,
      # nixpkgs for its platform.
      pkgs,
      # The NixOS state version its apps' NixOS forms are evaluated with:
      # the nodes' (modules/nixos/base/system.nix).
      stateVersion,
      # The top-level configuration (modules/top-level.nix: mkNixlab's
      # top.config.nixlab), which a node's modules read the lab from
      # (nixlab.top), with lab.secretsDir this host's own copies'.
      top,
    }:
    let
      vars = top.lab.settings;
      # What a node's native apps module (and the apps' own NixOS forms)
      # needs that a node has from elsewhere: sops-nix (with the host's own
      # key, its secrets installed by a unit, not at NixOS activation), the
      # merge-order bands, and nothing wiped at boot (os.wipesOnBoot off:
      # paths stay where they are).
      hostModule =
        moduleArgs@{
          config,
          pkgs,
          ...
        }:
        let
          native = import ../nixos/native/apps/common.nix (import ../nixos/native/apps/args.nix moduleArgs);
          # The units that read them: each app's (a Podman one's, or its
          # NixOS form's that it's known by), and its backup's.
          readers =
            map native.unitName (lib.filter (a: a.nixos == null || native.unitKnown a) apps)
            ++ lib.optionals native.backups (map (a: "nixlab-backup-${a.name}") native.backedUp);
        in
        {
          options.nixlab = {
            order = lib.mkOption {
              type = lib.types.raw;
              readOnly = true;
              default = nixlab.order;
            };
            persist = {
              root = lib.mkOption {
                type = lib.types.str;
                readOnly = true;
                default = "";
              };
              directories = lib.mkOption {
                type = lib.types.attrsOf lib.types.raw;
                default = { };
              };
              files = lib.mkOption {
                type = lib.types.attrsOf lib.types.raw;
                default = { };
              };
            };
          };
          config = {
            # What a node's modules read the lab from, and its hostname.
            nixlab.top = top;
            networking.hostName = host.hostname;
            sops = {
              age.keyFile = paths.ageKey;
              age.sshKeyPaths = [ ];
              gnupg.sshKeyPaths = [ ];
              useSystemdActivation = true;
            };
            # Its secrets at activation (system-manager starts what its
            # target wants), and before the apps (and their backups).
            systemd.services = lib.mkIf (config.sops.secrets != { }) (
              {
                sops-install-secrets.wantedBy = [ "multi-user.target" ];
              }
              // lib.genAttrs readers (_: {
                after = [ "sops-install-secrets.service" ];
                wants = [ "sops-install-secrets.service" ];
              })
            );
          };
        };
      lifted = lift {
        inherit pkgs stateVersion;
        modules = [
          inputs.sops-nix.nixosModules.sops
          # (nixlab.top's own option, and the native apps' module: a
          # node's, from the top-level evaluation.)
          top.modules.nixos.top
          hostModule
          top.modules.nixos.apps
        ]
        ++ map (a: a.nixos) (lib.filter (a: a.nixos != null) apps);
      };

      # The nightly upgrade, like a node's (autoUpgrade): main of
      # gitRepository built here and switched to, after every node's turn
      # (hosts by name, spaced like the nodes); a build or an activation
      # that fails leaves (or puts back) the last good system.
      au = vars.autoUpgrade;
      # The repository and branch the nodes read (gitRepository, or the
      # lab-hosted copy and its checked branch: modules/core/git-server).
      inherit (vars._nixlab) derived;
      # From the lab's own git server: only a commit signed with the cluster
      # key, verified into a local copy first and built from there
      # (modules/core/git-server/verified.nix).
      verifiedLib = nixlab.core.gitServer.verified;
      verified = verifiedLib.enabled vars;
      mirror = "/var/lib/nixlab-host/verified.git";
      verifiedFetch = verifiedLib.fetch {
        inherit pkgs mirror;
        url = derived.gitRepository;
        branch = derived.upgradeBranch;
        signers = pkgs.writeText "nixlab-allowed-signers" (verifiedLib.allowedSigners vars);
      };
      repo =
        if verified then
          "git+file://${mirror}?ref=${derived.upgradeBranch}"
        else
          "git+${derived.gitRepository}?ref=${derived.upgradeBranch}";
      position =
        lib.length (nixlab.nodes.all vars)
        + lib.lists.findFirstIndex (n: n == name) 0 (lib.attrNames vars.hosts);
      minutes = nixlab.nodes.upgradeStart vars position;
      pad = n: lib.fixedWidthString 2 "0" (toString n);
      upgrade = {
        systemd.services.nixlab-upgrade = {
          description = "nixlab: this host's system from ${repo}";
          path = [
            pkgs.git
            pkgs.coreutils
          ];
          serviceConfig.Type = "oneshot";
          script = ''
            set -u
            ${lib.optionalString verified ''
              ${lib.getExe verifiedFetch} >/dev/null || exit 1
            ''}
            out=$(${paths.nixBin}/nix --extra-experimental-features 'nix-command flakes' build --no-link --print-out-paths --refresh ${lib.escapeShellArg "${repo}#systemConfigs.${name}"}) \
              || { echo "nixlab: the new system doesn't build here: staying on the current system"; exit 1; }
            if [ "$(readlink -f ${paths.profile})" = "$out" ]; then echo "nixlab: up to date"; exit 0; fi
            ${paths.nixBin}/nix-env -p ${paths.profile} --set "$out"
            if ! "$out/bin/activate"; then
              echo "nixlab: the new system didn't activate: back to the last good one"
              ${paths.nixBin}/nix-env -p ${paths.profile} --rollback
              "$(readlink -f ${paths.profile})/bin/activate"
              exit 1
            fi
          '';
        };
        systemd.timers.nixlab-upgrade = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "*-*-* ${pad (minutes / 60)}:${pad (lib.mod minutes 60)}:00";
            Persistent = true;
          };
        };
      };
      dir = top.lab.secretsDir;
      secretFiles =
        if dir == null then
          [ ]
        else
          lib.unique (
            map (f: lib.removePrefix "${toString dir}/" f) (
              lib.filter (lib.hasPrefix "${toString dir}/") (
                map (s: toString s.sopsFile) (lib.attrValues lifted.config.sops.secrets)
              )
            )
          );
      missing = lib.filter (f: !builtins.pathExists (dir + "/${f}")) secretFiles;
    in
    {
      inherit secretFiles;
      system =
        if lifted.errors != [ ] then
          throw "nixlab: host ${host.hostname}:\n${lib.concatMapStrings (e: "  - ${e}\n") lifted.errors}"
        else if missing != [ ] then
          throw "nixlab: host ${host.hostname}: its own copies of its apps' Secrets aren't there yet (${toString dir}: ${lib.concatStringsSep ", " missing}): nixlab deploy-host ${name} makes them (nixlab secrets sync-hosts)"
        else
          inputs.system-manager.lib.makeSystemConfig {
            modules = [
              {
                nixpkgs.hostPlatform = host.system;
                nixpkgs.config.allowUnfree = true;
              }
              lifted.module
              # sops-nix's own group for what it decrypts (NixOS has it).
              (lib.mkIf (lifted.module.systemd.units ? "sops-install-secrets.service") {
                users.groups.keys = { };
              })
            ]
            ++ lib.optional au.enable upgrade;
          };
    };
}
