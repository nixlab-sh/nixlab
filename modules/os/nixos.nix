# This node's layers of its OS nixlab owns (os.ownsDisks, os.wipesOnBoot,
# and its own nodes.<name>.*: nixlab.nodes.osLayers), as NixOS options the
# rest reads (the disk layout, the wipe, the boot loader, sshd's host keys),
# and the warnings when they're still on in a NixOS configuration of your
# own (mkNixlab's nixosModules.<node>, which sets nixlab.os.imported): a
# machine nixlab didn't install, whose disk it would repartition and whose
# root it would wipe.
{
  nixlab.modules.nixos.os =
    { lib, config, ... }:

    let
      inherit (lib) mkOption types;
      inherit (config.nixlab.top) lab;
      inherit (lab) settings;
      node = lab.library.nodes.byHostname settings config.networking.hostName;
      layers = if node == null then settings.os else lab.library.nodes.osLayers settings node;
      cfg = config.nixlab.os;
      where = if node == null then "os" else "nodes.${node.hostname}";
      layer =
        name: description:
        mkOption {
          type = types.bool;
          readOnly = true;
          default = layers.${name};
          inherit description;
        };
    in
    {
      options.nixlab.os = {
        ownsDisks = layer "ownsDisks" "nixlab owns this node's disk layout and boot loader (os.ownsDisks).";
        wipesOnBoot = layer "wipesOnBoot" "nixlab wipes this node's root at every boot, keeping only /persist (os.wipesOnBoot).";
        imported = mkOption {
          type = types.bool;
          default = false;
          internal = true;
          description = "Set by mkNixlab's nixosModules.<node>: this configuration is your own (nixosSystem), on a machine nixlab didn't install.";
        };
      };

      config.warnings =
        lib.optional (cfg.imported && cfg.ownsDisks)
          "nixlab: ${where}.ownsDisks is on, in a NixOS configuration of your own (nixosModules): nixlab's disk layout (disko) replaces this machine's filesystems, and nixlab install would erase its disk. Keeping the machine as it is: ownsDisks = false and wipesOnBoot = false (docs: Coming from NixOS)."
        ++
          lib.optional (cfg.imported && cfg.wipesOnBoot)
            "nixlab: ${where}.wipesOnBoot is on, in a NixOS configuration of your own (nixosModules): every boot would wipe this machine's root, keeping only /persist. Keeping the machine as it is: wipesOnBoot = false (docs: Coming from NixOS).";
    };
}
