# The lab's size, following vars.nix (docs/adding-nodes.md): one machine or
# a cluster, grown or shrunk by changing profile, kubernetes.enable and
# nodes and pushing. As modules of nixlab's top-level evaluation
# (modules/top-level.nix; docs/architecture-direction.md, step F):
#   plan.nix   what the lab runs on its way to the size vars.nix declares,
#              and what holds it in place (pure: mkNixlab, the tools)
#   ops.nix    asking the cluster about a node and Longhorn (shell, shared
#              with nixlab remove-node and promote)
#   nixos.nix  the size controller on the first master, each node's way out
#              of the cluster, and the check that never turns k3s off
#              while it still holds apps' data (nixlab.modules.nixos.size)
{ lib }:

{
  topLevelModules = [ ./nixos.nix ];
  plan = import ./plan.nix { inherit lib; };
}
