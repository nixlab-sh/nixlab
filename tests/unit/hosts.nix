# Hosts (vars.nix hosts: Linux machines nixlab doesn't own, modules/hosts):
# - hosts: a lab with a host and an app's NixOS form on it renders the
#   host's system-manager config with the app's unit (its env on it), and
#   nothing of the machine's own (Nix settings, SSH, users of yours); the
#   app runs on no NixOS node, and the gateway reaches it at the host's
#   address;
# - hosts-lift: what an app's NixOS form adds over a bare NixOS is what's
#   lifted (its units, users, groups, tmpfiles rules), and NixOS-only parts
#   (an activation script) are refused;
# - hosts-refused: what a host doesn't have is refused, naming it: a core
#   service on it, a catalog app on it on Kubernetes, a hostname that's a
#   node's, an app's image (Podman), Secrets or data on the NAS there;
# - hosts-docs: the docs' table names every capability.
{
  lib,
  pkgs,
  expect,
  is,
  mkTestLab,
  hostLab,
  testImages,
}:

let
  lab = mkTestLab (hostLab { });
  sm = lab.systemConfigs.ubox.config;
  unitText = sm.systemd.units."greeter.service".text;
  capabilities = import ../../modules/hosts/capabilities.nix { inherit lib; };
  lift = import ../../modules/hosts/lift.nix { inherit lib; };
  lifted =
    modules:
    lift {
      inherit pkgs modules;
      stateVersion = "24.05";
    };
  caddy = builtins.toJSON lab.nixosConfigurations.tmaster.config.services.caddy.virtualHosts;

  # The lab with these settings over hostLab's, and its mistakes.
  errorsWith =
    overrides:
    (mkTestLab (
      lib.recursiveUpdate (hostLab { }) {
        inherit overrides;
      }
    )).errors;
  nativeErrorsWith = extra: (mkTestLab (hostLab extra)).nixidyEnv.config.nixlab.nativeAppErrors;
  mentions = what: errors: lib.any (lib.hasInfix what) errors;
in
{
  hosts = expect "hosts" [
    (is (sm.systemd.units ? "greeter.service") "the host's system has the app's unit")
    (is (
      lib.hasInfix "WHOAMI_PORT_NUMBER=8080" unitText && lib.hasInfix "WHOAMI_NAME=host" unitText
    ) "its unit as NixOS writes it, with the app's env")
    (is (lib.elem "multi-user.target"
      sm.systemd.units."greeter.service".wantedBy
    ) "it starts at boot (system-manager's target stands in for multi-user.target)")
    (is (!sm.nix.enable) "Nix's own settings stay the host's")
    (is (
      !(sm.environment.etc."ssh/sshd_config".enable or false)
      && !(sm.environment.etc."nix/nix.conf".enable or false)
    ) "no SSH or Nix configuration of nixlab's on the host")
    (is (!(sm.users.users ? ci)) "your user on the nodes isn't made on the host")
    (is (
      !(lab.nixosConfigurations.tmaster.config.systemd.services ? greeter)
    ) "the app runs on no NixOS node")
    (is (lib.hasInfix "192.168.1.3:8080" caddy) "the gateway reaches it at the host's address")
  ];

  hosts-lift =
    let
      l = lifted [
        {
          users.users.keeper = {
            isSystemUser = true;
            group = "keeper";
          };
          users.groups.keeper = { };
          systemd.tmpfiles.rules = [ "d /var/lib/keeper 0750 keeper keeper -" ];
          systemd.services.keeper = {
            wantedBy = [ "multi-user.target" ];
            serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
            serviceConfig.User = "keeper";
          };
        }
      ];
    in
    expect "hosts-lift" [
      (is (
        lib.attrNames l.module.systemd.units == [ "keeper.service" ]
      ) "only the app's own unit is lifted, none of a bare NixOS's")
      (is (
        lib.attrNames l.module.users.users == [ "keeper" ]
        && lib.attrNames l.module.users.groups == [ "keeper" ]
      ) "its user and group, none of a bare NixOS's")
      (is (
        l.module.systemd.tmpfiles.rules == [ "d /var/lib/keeper 0750 keeper keeper -" ]
      ) "its tmpfiles rules")
      (is (l.errors == [ ]) "nothing refused")
      (is (mentions capabilities.nixosOnly.title
        (lifted [ { system.activationScripts.nixlabTest = "true"; } ]).errors
      ) "an activation script (NixOS-only) is refused")
    ];

  hosts-refused = expect "hosts-refused" [
    (is (lab.errors == [ ]) "the host lab itself has no mistakes")
    (is (mentions "gateway.node names a host" (errorsWith {
      gateway.node = "ubox";
    })) "a core service on a host is refused")
    (is (mentions "apps.uptime-kuma.node names a host" (errorsWith {
      apps.uptime-kuma = {
        enable = true;
        node = "ubox";
        runtime = "kubernetes";
      };
    })) "a catalog app on a host on Kubernetes is refused")
    (is (mentions "is a node's hostname too" (errorsWith {
      hosts.ubox.hostname = "tmaster";
    })) "a host with a node's hostname is refused")
    (is (mentions capabilities.podmanApps.title (nativeErrorsWith {
      nixos = null;
      image = testImages.whoami;
    })) "an app's image (Podman) on a host is refused")
    (is (mentions capabilities.secrets.title (nativeErrorsWith {
      secretEnv.TOKEN = {
        secret = "greeter";
        key = "token";
      };
    })) "an app's Secrets on a host are refused")
    (is (
      !(builtins.tryEval
        (mkTestLab (hostLab {
          nixos = null;
          image = testImages.whoami;
        })).systemConfigs.ubox.drvPath
      ).success
    ) "and the host's system isn't built then")
  ];

  hosts-docs =
    let
      page = builtins.readFile ../../docs/other-linux-hosts.md;
    in
    expect "hosts-docs" (
      lib.mapAttrsToList (
        n: c:
        is (lib.hasInfix "| ${c.title} |" page) "docs/other-linux-hosts.md's table names ${n} (${c.title})"
      ) capabilities
    );
}
