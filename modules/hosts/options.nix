# Hosts, as vars.nix sees them (modules/vars/options.nix imports this): Linux
# machines nixlab doesn't own (Ubuntu, Debian, ...), which run only native
# apps, through system-manager (./system-manager.nix), and the checks that
# keep everything else off them (./capabilities.nix: what a host has and
# what it doesn't). Docs: docs/other-linux-hosts.md.
{
  lib,
  config,
  options,
  ...
}:

let
  # The shared library: the settings evaluation's own `lib`
  # (lib.nixlab: modules/vars/default.nix), not a module argument.
  inherit (lib) nixlab;
  inherit (lib) mkOption types;
  capabilities = import ./capabilities.nix { inherit lib; };

  host = types.submodule {
    options = {
      hostname = mkOption {
        type = types.str;
        description = "The host's hostname: an app runs there with apps.<name>.node set to it.";
      };
      address = mkOption {
        type = types.addCheck types.str nixlab.net.isIPv4 // {
          description = "IPv4 address (like 192.168.1.30)";
        };
        description = "Its fixed IP (DHCP reservation): the lab's gateway reaches its apps there, and nixlab deploy-host reaches it over SSH.";
      };
      system = mkOption {
        type = types.enum [
          "x86_64-linux"
          "aarch64-linux"
        ];
        default = "x86_64-linux";
        description = "The host's platform.";
      };
      user = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Your user on it, for SSH (with sudo, for the activation). Default: username.";
      };
    };
  };

  hosts = lib.attrValues config.hosts;
  nodeHostnames = lib.catAttrs "hostname" (lib.attrValues config.nodes);
  hostnames = lib.catAttrs "hostname" hosts;
  check = assertion: message: { inherit assertion message; };
  # Each refused capability's settings (its `uses`), with its fix.
  refusals = lib.concatLists (
    lib.mapAttrsToList (
      _: c:
      map (s: check false "${s} names a host (hosts): ${c.title} isn't available on a host: ${c.fix}") (
        (c.uses or (_: [ ])) config
      )
    ) capabilities
  );
  # Catalog apps placed on a host (their node one of the hosts).
  onHosts = lib.attrNames (
    lib.filterAttrs (
      _: a: a != null && (a.enable or false) && lib.elem (a.node or null) hostnames
    ) config.apps
  );
in
{
  options.hosts = mkOption {
    type = types.attrsOf host;
    default = { };
    description = "Linux machines nixlab doesn't own (Ubuntu, Debian, ...): they run only native apps, through system-manager, beside what's already there; nixlab never touches their disks, users, SSH or firewall (docs: Running nixlab apps on Ubuntu, Debian and other Linux).";
  };

  # (Not in the settings-only evaluation, for the docs: it has no checks.)
  config = lib.optionalAttrs (options ? assertions) {
    assertions = [
      (check (lib.intersectLists hostnames nodeHostnames == [ ])
        "hosts: ${toString (lib.intersectLists hostnames nodeHostnames)} is a node's hostname too: a machine is either a node (nixlab owns it) or a host"
      )
      (check (
        lib.length hostnames == lib.length (lib.unique hostnames)
      ) "hosts: two hosts have the same hostname")
      (check (lib.intersectLists (lib.attrNames config.hosts) (lib.attrNames config.nodes) == [ ])
        "hosts: ${toString (lib.intersectLists (lib.attrNames config.hosts) (lib.attrNames config.nodes))} is a key in nodes too: give the host another name"
      )
    ]
    ++ refusals;

    warnings = lib.optional (config.backups.apps.enable && onHosts != [ ]) (
      "${lib.concatMapStringsSep ", " (n: "apps.${n}") onHosts} run on a host: "
      + "${capabilities.backups.what}. ${capabilities.backups.fix}."
    );
  };
}
