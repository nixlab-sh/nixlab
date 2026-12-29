{
  config,
  lib,
  pkgs,
  engine,
  nodeCommands,
  ...
}:

with lib;
{
  # mkOrder config.nixlab.order.packages.bootstrap: explicit merge order
  # (lib/helpers/order.nix) for environment.systemPackages, written from
  # several files.
  environment.systemPackages = mkOrder config.nixlab.order.packages.bootstrap (
    with pkgs;
    [
      kubectl
      kubernetes-helm
    ]
    # `flux get kustomizations`, `flux resume kustomization longhorn`, ...
    # The GitOps engine's CLI (flux, ...).
    ++ optionals (engine != null) (engine.cli pkgs)
    ++ map (c: c.package) nodeCommands
    # `nixlab <command>` for them (each nixlab-<command> works too).
    ++ optional (nodeCommands != [ ]) (
      (import ../../../../tools/cli.nix { inherit pkgs; }).mkCli {
        where = "on this node; most need sudo";
        commands = nodeCommands;
      }
    )
  );
}
