# An app's NixOS form, lifted onto a host (./system-manager.nix): the
# modules are evaluated as NixOS (a container, so nothing of a machine:
# boot, disks, kernel) next to the same NixOS without them, and what they
# add is handed to system-manager, which knows these options too:
#   - systemd units (services, timers, sockets, ...) as NixOS writes them,
#     and the packages they ship units in (systemd.packages);
#   - users and groups;
#   - tmpfiles rules and settings;
#   - /etc files (but systemd's and tmpfiles' own directories: the units
#     and tmpfiles above are system-manager's to write there);
#   - packages (environment.systemPackages).
# What it would need beyond those (activation scripts, setuid wrappers) is
# refused (`errors`): a NixOS node runs it. Whatever else NixOS would do
# for it on a node (its firewall, kernel settings) is the host's own.
{ lib }:

{
  pkgs,
  modules,
  stateVersion,
}:

let
  capabilities = import ./capabilities.nix { inherit lib; };
  evalWith =
    ms:
    (pkgs.nixos {
      imports = ms;
      boot.isContainer = true;
      system.stateVersion = stateVersion;
    }).config;
  bare = evalWith [ ];
  apps = evalWith modules;

  # What `apps` has that `bare` doesn't, by name.
  added =
    path: removeAttrs (lib.getAttrFromPath path apps) (lib.attrNames (lib.getAttrFromPath path bare));
  addedList = path: lib.subtractLists (lib.getAttrFromPath path bare) (lib.getAttrFromPath path apps);
  # (Under these, /etc is the units' and tmpfiles' own: system-manager
  # writes those from systemd.units and systemd.tmpfiles.)
  ownedEtc = [
    "systemd/"
    "tmpfiles.d/"
  ];

  units = lib.filterAttrs (_: u: u.enable) (added [
    "systemd"
    "units"
  ]);
  etc = lib.filterAttrs (n: e: e.enable && !lib.any (p: lib.hasPrefix p n) ownedEtc) (added [
    "environment"
    "etc"
  ]);
  nixosOnly =
    lib.attrNames (added [
      "system"
      "activationScripts"
    ])
    ++ lib.attrNames (added [
      "security"
      "wrappers"
    ]);
in
{
  # (Its failed assertions too: a NixOS evaluation only checks them when
  # it's built, and this one never is.)
  errors =
    map (a: a.message) (lib.filter (a: !a.assertion) apps.assertions)
    ++ lib.optional (nixosOnly != [ ]) (
      "${capabilities.nixosOnly.title} (${lib.concatStringsSep ", " nixosOnly}): "
      + "${capabilities.nixosOnly.what}, which a host doesn't have: ${capabilities.nixosOnly.fix}"
    );

  # (The apps' NixOS evaluation itself: what they read, e.g. their
  # sops.secrets.)
  config = apps;

  module = {
    systemd = {
      units = lib.mapAttrs (_: u: {
        inherit (u)
          text
          wantedBy
          requiredBy
          overrideStrategy
          ;
      }) units;
      packages = addedList [
        "systemd"
        "packages"
      ];
      tmpfiles = {
        rules = addedList [
          "systemd"
          "tmpfiles"
          "rules"
        ];
        # (Each entry's type is its name there, set again by
        # system-manager.)
        settings =
          lib.mapAttrs (_: lib.mapAttrs (_: lib.mapAttrs (_: e: removeAttrs e [ "type" ])))
            (added [
              "systemd"
              "tmpfiles"
              "settings"
            ]);
      };
    };
    users = {
      users =
        lib.mapAttrs
          (_: u: {
            inherit (u)
              isSystemUser
              isNormalUser
              group
              description
              home
              createHome
              uid
              ;
          })
          (added [
            "users"
            "users"
          ]);
      groups = lib.mapAttrs (_: g: { inherit (g) gid; }) (added [
        "users"
        "groups"
      ]);
    };
    environment = {
      etc = lib.mapAttrs (_: e: {
        inherit (e)
          source
          mode
          user
          group
          ;
      }) etc;
      systemPackages = addedList [
        "environment"
        "systemPackages"
      ];
    };
  };
}
