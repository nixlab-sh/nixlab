moduleArgs@{
  config,
  lib,
  pkgs,
  ...
}:

let
  # What this module reads of the lab: the top-level evaluation's
  # configuration (nixlab.top, modules/top-level.nix), not module
  # arguments threaded in through specialArgs.
  topLab = config.nixlab.top.lab;
  inherit (topLab) inputs;
  inherit (topLab.settings) username;
  userVars = topLab.settings;
  # Its parts take the same `args` they always did.
  args = moduleArgs // {
    inherit inputs username userVars;
  };
in
{
  imports = [
    ./packages
    ./sops
    # (The disk layout and the wipe at boot, disko/ and impermanence/, are
    # on nixlab's top-level evaluation: modules/os/.)
    ./encryption
    ../cluster/k3s.nix
    ../cluster/isolation-drops.nix
    ../extras/nas
    ../extras/power
    ../extras/tailscale
    ../cluster/bootstrap
    ../cluster/leftovers.nix
    ./auto-upgrade
  ];

  config = lib.mkMerge [
    (import ./system.nix args)
    (import ./nix.nix args)
    (import ./boot.nix args)
    (import ./services.nix args)
    (import ./networking.nix args)
    (import ./users-ssh.nix args)
  ];
}
