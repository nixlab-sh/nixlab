{
  inputs,
  mkNixlab,
  mkTools,
  devPackages, # what nixlab's own `nix develop` has (flake.nix)
}:

# The whole flake of a homelab repo (see template/flake.nix):
#   outputs = { nixlab, ... }: nixlab.lib.mkFlake { src = ./.; };
# Reads vars.nix, secrets.yaml, secrets/k8s/,
# hosts/<hostname>/hardware-configuration.nix, apps/ and pins/ from `src`;
# each can be overridden (lab-args.nix: its arguments, the same an ejected
# lab's flake reads its repo with).
args:

let
  system = "x86_64-linux";
  pkgs = inputs.nixpkgs.legacyPackages.${system};
  inherit (pkgs) lib;

  a = import ./lab-args.nix args;
  inherit (a) vars varsFile extraCatalog;
  lab = mkNixlab (removeAttrs a [ "varsFile" ]);
  tools = mkTools {
    inherit vars extraCatalog;
    inherit (lab) catalogApps size;
    paths.vars = varsFile;
    secretsData = {
      inherit (lab.nixidyEnv.config.nixlab.secrets) declared values;
      # Each host's apps' Secrets (nixlab secrets sync-hosts).
      hosts = lab.hostSecrets;
    };
    appsData = import ./apps-data.nix (
      {
        inherit lib pkgs;
        inherit (lab.nixidyEnv) config;
        catalog = lab.catalogApps;
      }
      // lib.optionalAttrs (lab.nixosConfigurations != { }) {
        inherit ((lib.head (lib.attrValues lab.nixosConfigurations)).config.system) stateVersion;
      }
    );
  };
  # Your master as a local VM (tools/install/local-vm.nix): nix run .#vm.
  localVm = import ../../tools/install/local-vm.nix {
    inherit
      lib
      pkgs
      lab
      vars
      ;
  };
in
{
  # Kubernetes manifests, rendered by CI (.github/workflows/k8s-render.yml)
  # into the branch Argo CD syncs from. Preview: nixlab render
  nixidyEnvs.${system} = lab.nixidyEnvs;
  # nixosModules: each node as one NixOS module, for a NixOS configuration
  # of your own (docs/coming-from-nixos.md, "Use nixlab inside your
  # existing flake or machine").
  # Each host's system (vars.nix hosts): nixlab deploy-host activates it.
  inherit (lab)
    nixosConfigurations
    colmena
    nixosModules
    systemConfigs
    ;

  # nix run . -- <command> (nixlab <command>), or nix run .#<command> as before.
  apps.${system} =
    let
      apps = builtins.mapAttrs (_: drv: {
        type = "app";
        program = "${drv}/bin/${drv.name}";
      }) tools;
    in
    apps
    // {
      default = apps.nixlab;
      # Your master as a local VM (tools/install/local-vm.nix).
      vm = {
        type = "app";
        program = "${localVm}/bin/nixlab-vm";
      };
    };

  # `nix flake check`: your manifests render and every node's configuration
  # evaluates (CI also builds them; see .github/workflows/ci.yml).
  checks.${system} = {
    manifests = lab.nixidyEnv.environmentPackage;
  }
  // lib.mapAttrs' (
    name: node:
    lib.nameValuePair "node-${name}"
      # Evaluation only: without its string context, the derivation path
      # doesn't make the check depend on (and so build) the whole system.
      (
        pkgs.writeText "node-${name}" (
          builtins.unsafeDiscardStringContext node.config.system.build.toplevel.drvPath
        )
      )
  ) lab.nixosConfigurations
  // tools;

  # What `nix run .#fix` reads and builds to keep each catalog entry's
  # native package and image on one release (versions.nix): nixlab's
  # entries and yours, by your pins over nixlab's.
  # And for a host (vars.nix hosts), on its platform: age, which nixlab
  # deploy-host makes its own key with there, before its system (which
  # needs that key's Secrets) can be built.
  legacyPackages =
    lib.recursiveUpdate
      (lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (s: {
        nixlabHost.age = inputs.nixpkgs.legacyPackages.${s}.age;
      }))
      {
        ${system} = {
          nixlabVersions = import ./versions.nix {
            inherit (lab.nixlabLib) catalog;
            inherit pkgs;
          };
          # Your master as a local VM, as a package (legacyPackages: not
          # evaluated by `nix flake check`, so a lab without a master is
          # fine): `nix build .#vm.system` is the VM's system.
          vm = localVm;
        };
      };

  # `nix fmt`: your repo's Nix in nixfmt's style (the official one, RFC 166).
  formatter.${system} = pkgs.nixfmt-tree;

  # `nix develop`: nixlab, and everything the docs use.
  devShells.${system}.default = pkgs.mkShell {
    packages = devPackages ++ [ tools.nixlab ];
  };
}
