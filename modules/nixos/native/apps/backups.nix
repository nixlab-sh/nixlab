# Native apps' data, backed up like Kubernetes apps' volumes, into the same
# S3 target and repositories (one per volume, named after it, as its claim
# on Kubernetes), on backups.apps.schedule; restic wrappers and
# nixlab-restore-app for doing it, and undoing it, by hand.
#
# A plain value (not a NixOS module/import): see ./assertions.nix for why.
args@{
  lib,
  pkgs,
  config,
  nixlab,
  ...
}:

let
  shared = import ./common.nix args;
  inherit (shared)
    mine
    backups
    backedUp
    onCalendar
    resticService
    backupScript
    resticWrappers
    restoreApp
    pruneArgs
    gitServerHere
    gitServerRepo
    ;
  # The lab-hosted repository's Forgejo's restic (modules/core/git-server), by hand:
  # restic-nixlab-git <restic arguments> (e.g. snapshots, or restore
  # latest --target / with nixlab-git stopped).
  gitServerRestic = pkgs.writeShellApplication {
    name = "restic-nixlab-git";
    runtimeInputs = [ pkgs.restic ];
    text = ''
      set -a
      # shellcheck disable=SC1091
      . ${config.sops.templates."native-restic-s3.env".path}
      set +a
      export RESTIC_PASSWORD_FILE=${config.sops.secrets.native-restic-password.path}
      exec restic -r ${lib.escapeShellArg gitServerRepo} "$@"
    '';
  };
in
lib.mkMerge [
  (lib.mkIf gitServerHere {
    # Backed up like the apps' data, on the same schedule, Forgejo stopped
    # meanwhile (its SQLite database consistent), started again after.
    systemd.services.nixlab-backup-git = {
      description = "nixlab: back the lab-hosted repository up";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = [
        pkgs.restic
        pkgs.coreutils
        pkgs.systemd
      ];
      script = ''
        trap 'systemctl start --no-block nixlab-git.service || true' EXIT
        systemctl stop nixlab-git.service
        r=${lib.escapeShellArg gitServerRepo}
        restic -r "$r" cat config >/dev/null 2>&1 </dev/null || restic -r "$r" init </dev/null
        cd ${lib.escapeShellArg nixlab.core.gitServer.dir}
        restic -r "$r" backup --tag nixlab-backup . </dev/null
        ${lib.optionalString (pruneArgs != [ ]) ''
          restic -r "$r" forget --prune ${lib.escapeShellArgs pruneArgs} </dev/null
        ''}
      '';
      serviceConfig = resticService // {
        Type = "oneshot";
        TimeoutStartSec = "6h";
      };
    };
    systemd.timers.nixlab-backup-git = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = onCalendar;
        Persistent = true;
      };
    };
    environment.systemPackages = [ gitServerRestic ];
  })
  (lib.mkIf (mine != [ ]) {
    # Backed up like Kubernetes apps' volumes (backupScript), on the
    # same schedule.
    systemd.services = lib.mkIf backups (
      lib.listToAttrs (
        map (
          a:
          lib.nameValuePair "nixlab-backup-${a.name}" {
            description = "nixlab: back ${a.name} up";
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            path = [
              pkgs.restic
              pkgs.systemd
              pkgs.coreutils
            ];
            script = backupScript a;
            # Only what changed is uploaded (minutes); the app is
            # stopped meanwhile, so a run still going after 6 hours
            # is stopped, and the app started again (its trap).
            serviceConfig = resticService // {
              Type = "oneshot";
              TimeoutStartSec = "6h";
            };
          }
        ) backedUp
      )
    );
    systemd.timers = lib.mkIf backups (
      lib.listToAttrs (
        map (
          a:
          lib.nameValuePair "nixlab-backup-${a.name}" {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnCalendar = onCalendar;
              Persistent = true;
            };
          }
        ) backedUp
      )
    );
    environment.systemPackages = lib.mkIf backups (
      resticWrappers ++ lib.optional (backedUp != [ ]) restoreApp
    );
  })
]
