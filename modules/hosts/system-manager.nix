# A host's system (vars.nix hosts.<name>): the native apps whose node is its
# hostname, their NixOS forms lifted onto it (./lift.nix) and activated by
# system-manager beside what's already there. Nothing else of nixlab's:
# no disko, impermanence, boot loader, kernel, users of yours, SSH,
# firewall or Nix settings (system-manager leaves those alone unless told
# to, and nothing here tells it). The flake's systemConfigs.<name>
# (mkNixlab), deployed by nixlab deploy-host (tools/hosts/deploy-host.nix).
{
  lib,
  # The flake's inputs: system-manager (makeSystemConfig).
  inputs,
  # The shared library (lib/): nativeState.
  nixlab,
}:

let
  lift = import ./lift.nix { inherit lib; };
in
{
  system =
    {
      # Its settings (hosts.<name>).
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
    }:
    let
      # Each app's env goes to its unit, as on a node
      # (modules/nixos/native/apps/secrets.nix): the one named like the
      # app, else the one with its state (nativeState.unitOf).
      envOf =
        a:
        let
          services = nixlab.nativeState.servicesOf {
            inherit pkgs stateVersion;
            module = a.nixos;
          };
          unit = lib.removeSuffix ".service" (
            nixlab.nativeState.unitOf {
              inherit (a) name state unit;
              inherit services;
            }
          );
        in
        lib.optionalAttrs (a.env != { } && services ? ${unit}) {
          systemd.services.${unit}.environment = a.env;
        };
      lifted = lift {
        inherit pkgs stateVersion;
        modules = lib.concatMap (a: [
          a.nixos
          (envOf a)
        ]) apps;
      };
    in
    if lifted.errors != [ ] then
      throw "nixlab: host ${host.hostname}:\n${lib.concatMapStrings (e: "  - ${e}\n") lifted.errors}"
    else
      inputs.system-manager.lib.makeSystemConfig {
        modules = [
          {
            nixpkgs.hostPlatform = host.system;
            nixpkgs.config.allowUnfree = true;
          }
          lifted.module
        ];
      };
}
