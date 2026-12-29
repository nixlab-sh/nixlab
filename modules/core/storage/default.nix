# Storage (storage.*): Longhorn, nixlab's only storage backend today, and
# its gated chart updates. Not a core service behind one interface
# (Kubernetes only, one backend): only its files, as modules of nixlab's
# top-level evaluation (modules/top-level.nix;
# docs/architecture-direction.md, step F).
{ lib }:

{
  # Its settings (options.nix: nixlab.modules.vars.storage), Longhorn's
  # gated sync on the primary master (modules/nixos/cluster/
  # longhorn-update.nix: nixlab.modules.nixos.storage, next to the tool it
  # builds) and Longhorn itself (longhorn.nix: nixlab.modules.nixidy.storage).
  # Nothing else imports these files: base/configuration.nix, nixidy.nix
  # and modules/vars/options.nix each import their class's collected
  # modules, whichever features they come from.
  topLevelModules = [
    ./options.nix
    ../../nixos/cluster/longhorn-update.nix
    ./longhorn.nix
  ];
}
