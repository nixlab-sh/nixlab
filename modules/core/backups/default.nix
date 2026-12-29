# Backups (backups.*, docs/backups.md): Longhorn's volume backups and
# their off-site copy, per-app backups (VolSync, restic), and the node side
# (k3s' etcd snapshots off-site, the backups' maintenance). Not a core
# service behind one interface (per-app backups already work on both
# runtimes on their own; the native apps' own restic is part of their
# runtime, modules/nixos/native/apps/backups.nix): only its files, as
# modules of nixlab's top-level evaluation (modules/top-level.nix;
# docs/architecture-direction.md, step F).
{ lib }:

{
  # Its settings (options.nix: nixlab.modules.vars.backups), the node side
  # (modules/nixos/cluster/backup-safety.nix: nixlab.modules.nixos.backups,
  # next to the tools it builds) and the Kubernetes side (volumes.nix,
  # apps.nix: nixlab.modules.nixidy.backups). Nothing else imports these
  # files: base/configuration.nix, nixidy.nix and modules/vars/options.nix
  # each import their class's collected modules, whichever features they
  # come from.
  topLevelModules = [
    ./options.nix
    ../../nixos/cluster/backup-safety.nix
    ./volumes.nix
    ./apps.nix
  ];
}
