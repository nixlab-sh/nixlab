# The apps' runtime, both sides (docs/architecture.md): a native app on
# its node (modules/nixos/native/apps: its NixOS service or Podman
# container, its data, Secrets, backups and its side of the runtime
# switch) and what the render gives it (modules/k8s/native-apps.nix: its
# Service, route and names; modules/k8s/handover.nix: the runtime switch's
# Kubernetes side). Not a core service behind one interface: the runtime
# every app (the catalog's or yours) runs on. Its files are modules of
# nixlab's top-level evaluation (modules/top-level.nix;
# docs/architecture-direction.md, step F). The catalog itself
# (./catalog.nix) and the runtime switch's library (./handover) stay
# plain functions mkNixlab applies (lib/build/mk-nixlab.nix): what they
# give depends on which apps the lab turns on, which no module's list of
# imports can.
{ lib }:

{
  # The native apps' NixOS module (nixlab.modules.nixos.apps) and their
  # nixidy modules (nixlab.modules.nixidy.apps). Nothing else imports
  # these files: node.nix and nixidy.nix each import their class's
  # collected modules, whichever features they come from.
  topLevelModules = [
    ../nixos/native/apps
    ../k8s/native-apps.nix
    ../k8s/handover.nix
  ];
}
