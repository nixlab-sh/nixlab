# The layers of a node's OS nixlab owns, as vars.nix sees them: a module of
# nixlab's top-level evaluation (modules/top-level.nix), contributing these
# settings to nixlab.modules.vars.os, which modules/vars/options.nix imports
# with every other feature's (nixlab.core.top). Lab-wide under os, and per
# node (nodes.<name>.ownsDisks, .wipesOnBoot: null takes the lab's), read
# through nixlab.nodes.osLayers. Both on by default (a machine nixlab
# installs); both off: nixlab inside a NixOS machine you already have
# (docs/coming-from-nixos.md, "Use nixlab inside your existing flake or
# machine").
{
  nixlab.modules.vars.os =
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
      layer =
        description:
        mkOption {
          type = types.bool;
          default = true;
          inherit description;
        };
      perNode =
        description:
        mkOption {
          type = types.nullOr types.bool;
          default = null;
          inherit description;
        };
      nodes = lib.attrValues config.nodes;
      layersOf = nixlab.nodes.osLayers config;
    in
    {
      options = {
        os = mkOption {
          type = types.submodule {
            options = {
              ownsDisks = layer "nixlab partitions and formats each node's disk (nodes.<name>.disk) when it installs it, and sets up its boot loader. false: the machine's own filesystems and boot loader stay as they are (its hardware-configuration.nix has them): nixlab install refuses such a node, you add nixlab to the NixOS it already runs. nodes.<name>.ownsDisks for one node.";
              wipesOnBoot = layer "The root is wiped at every boot, and only what nixlab keeps in /persist survives (impermanence). Needs ownsDisks (its disk layout). false: nothing is wiped, every path stays where it is (apps' data at the same paths). nodes.<name>.wipesOnBoot for one node.";
            };
          };
          default = { };
          description = "The layers of the nodes' OS nixlab owns: their disk layout and boot loader, and wiping the root at boot. Both off: nixlab inside a NixOS machine you already have, without repartitioning or wiping it.";
        };
        # More settings of each node (modules/vars/options.nix declares the
        # rest: the same option, its submodules merged).
        nodes = mkOption {
          type = types.attrsOf (
            types.submodule {
              options = {
                ownsDisks = perNode "This node's os.ownsDisks (null: the lab's).";
                wipesOnBoot = perNode "This node's os.wipesOnBoot (null: the lab's).";
              };
            }
          );
        };
      };

      # (Only where the checks across settings are declared: the settings
      # evaluation mkNixlab runs, not an options-only one, e.g. the docs'.)
      config = lib.optionalAttrs (options ? assertions) {
        assertions = lib.concatMap (
          n:
          let
            l = layersOf n;
          in
          [
            {
              assertion = l.ownsDisks || !l.wipesOnBoot;
              message = "nodes.${n.hostname}: wipesOnBoot needs ownsDisks (the wipe resets nixlab's own disk layout): turn wipesOnBoot off too, or ownsDisks on";
            }
            {
              assertion = l.ownsDisks || !n.encrypt;
              message = "nodes.${n.hostname}: encrypt needs ownsDisks (nixlab encrypts the disk when it partitions it): with ownsDisks off, encrypt it yourself, as the machine is";
            }
            {
              assertion = !l.ownsDisks || n.disk != null;
              message = "nodes.${n.hostname}: give it a disk (nodes.${n.hostname}.disk, e.g. /dev/nvme0n1: lsblk lists them), the one nixlab installs on, or turn ownsDisks off for a machine whose disks stay as they are";
            }
          ]
        ) nodes;
      };
    };
}
