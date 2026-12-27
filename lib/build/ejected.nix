{ inputs }:

# The flake outputs of an ejected lab (`nixlab eject`, docs/eject.md): the
# same machines as the lab built them, from the copy of nixlab's source the
# eject put next to them (platform/), with no nixlab flake input. The
# ejected flake.nix is only its inputs and
#   outputs = inputs: import ./platform/lib/build/ejected.nix { inherit inputs; } { src = ./.; };
# Takes mkFlake's arguments (lab-args.nix): the repo's files from `src`,
# each can be overridden (extraNixosModules, ...). What it no longer has:
# nixlab's commands (`nix run .#...`), its checks and its Renovate preset.
args:

let
  system = "x86_64-linux";
  pkgs = inputs.nixpkgs.legacyPackages.${system};
  lab = import ./mk-nixlab.nix { inherit inputs; } (
    removeAttrs (import ./lab-args.nix args) [ "varsFile" ]
  );
in
{
  # nixos-rebuild switch --flake .#<hostname> --target-host <user>@<address> --sudo
  inherit (lab) nixosConfigurations;
  # The Kubernetes manifests (with Kubernetes on): nix build
  # .#nixidyEnvs.x86_64-linux.homelab.environmentPackage renders them into
  # ./result, the same render the lab's CI pushed for Argo CD.
  nixidyEnvs.${system} = lab.nixidyEnvs;
  # `nix develop`: what the ejected README's commands use.
  devShells.${system}.default = pkgs.mkShell {
    packages = with pkgs; [
      age
      sops
      restic
      nixos-rebuild
    ];
  };
  formatter.${system} = pkgs.nixfmt-tree;
}
