# The layers of a node's OS nixlab owns (os.ownsDisks, os.wipesOnBoot, and
# each node's own: docs/coming-from-nixos.md, "Use nixlab inside your
# existing flake or machine"), as modules of nixlab's top-level evaluation
# (modules/top-level.nix; docs/architecture-direction.md, step F):
#   options.nix       the settings (nixlab.modules.vars.os)
#   nixos.nix         what this node's are, as NixOS options every other
#                     module reads (nixlab.os.*), and the warnings when
#                     they're on in a flake of your own
#                     (nixlab.modules.nixos.os)
#   disko/            the disk layout and the boot loader's partitions, with
#                     os.ownsDisks (nixlab.modules.nixos.disko)
#   impermanence/     the wipe at boot and what's kept in /persist across it,
#                     with os.wipesOnBoot (nixlab.modules.nixos.impermanence):
#                     nixlab.persist.directories/files, which every module
#                     writes either way, become plain paths without it
{ lib }:

{
  topLevelModules = [
    ./options.nix
    ./nixos.nix
    ./disko
    ./impermanence
  ];
}
